import XCTest
@testable import SigmaCore

final class RawEffectsPlotTests: XCTestCase {
    func testUnbalancedMeansTextOrderAndFullMatrix() throws {
        let sheet = Worksheet(id: 1, name: "Analysis", rowCount: 5, columns: [
            Column(id: "C1", name: "A", kind: .text, values: ["z", "a", "z", "z", "a"].map(Cell.text)),
            Column(id: "C2", name: "B", kind: .numeric, values: [2, 1, 2, 1, 2].map(Cell.number)),
            Column(id: "C3", name: "C", kind: .numeric, values: [1, 2, 1, 2, 2].map(Cell.number)),
            Column(id: "C4", name: "Y", kind: .numeric, values: [.number(2), .number(4), .number(8), .number(2), .missing])
        ])
        let book = Workbook(name: "Analysis", sheets: [sheet])
        let result = try SessionCommands.execute("""
            MAIN C1-C2;
              RESPONSE C4;
              TITLE "Raw means";
              YMIN 0;
              YMAX 10.
            INTERACT C1-C3;
              RESPONSE C4;
              FULL.
            INTERACT C1-C3;
              RESPONSE C4.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 3)
        let main = try XCTUnwrap(result.reports.first?.minitabTables)
        XCTAssertEqual(main[0].title, "Raw means")
        XCTAssertEqual(main[0].rows[0][2...4].map(\.number), [4, 0, 10])
        XCTAssertEqual(main[1].rows.map { $0[0].text }, ["z", "a"])
        XCTAssertEqual(main[1].rows.map { $0[2].number }, [4, 4])
        XCTAssertEqual(main[2].rows.map { $0[2].number }, [3, 5])
        let full = try XCTUnwrap(result.reports[1].minitabTables)
        XCTAssertEqual(full.count, 7)
        XCTAssertEqual(result.reports[2].minitabTables?.count, 4)
        XCTAssertEqual(full[1].rows.count, 3)
        XCTAssertEqual(Array(full[1].headers.prefix(2)), ["B", "A"])
        XCTAssertEqual(full[1].rows.map { $0[2].number }, [2, 4, 5])
        XCTAssertEqual(full[3].rows.map { $0[2].number }, [2, 5, 4])
    }
}
