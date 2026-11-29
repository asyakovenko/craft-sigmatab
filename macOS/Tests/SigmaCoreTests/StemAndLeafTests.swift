import XCTest
@testable import SigmaCore

final class StemAndLeafTests: XCTestCase {
    func testPublishedFatContentExample() throws {
        let values = [15.2, 12.4, 15.4, 16.5, 15.9, 17.1, 16.9, 14.3, 19.1, 18.2,
                      18.5, 16.3, 20, 19.2, 12.3, 12.8, 17.9, 16.3, 18.7, 16.2]
        let column = Column(id: "C1", name: "Percent Fat", kind: .numeric, values: values.map(Cell.number))
        let result = try StemAndLeaf.tables(column: column, by: nil, trim: false, increment: nil) {}
        XCTAssertEqual(result.first?.rows.map { $0[2] }, [.text("348"), .missing, .text("3"), .text("249"),
                                                         .text("23359"), .text("19"), .text("257"), .text("12"), .text("0")])
        XCTAssertEqual(result.first?.rows.map { $0[0] }, ["3", "3", "4", "7", "(5)", "8", "6", "3", "1"].map(Cell.text))
    }

    func testSplitNegativeStemsAndTrim() throws {
        let column = Column(id: "C1", name: "Value", kind: .numeric,
                            values: [-100, -9, -6, -4, -2, 0, 3, 7, 100].map { .number(Double($0)) })
        let sheet = Worksheet(id: 1, name: "Data", rowCount: 9, columns: [column])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("STEM-AND-LEAF C1;\nTRIM;\nINCREMENT 5.", workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        let rows = try XCTUnwrap(result.reports.first?.minitabTables?.first?.rows)
        XCTAssertEqual(rows.map { $0[1] }, ["LO", "-0", "-0", "0", "0", "HI"].map(Cell.text))
        XCTAssertEqual(rows[1][2], .text("96"))
        XCTAssertEqual(rows[2][2], .text("42"))
    }
}
