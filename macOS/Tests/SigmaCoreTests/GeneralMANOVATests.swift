import XCTest
@testable import SigmaCore

final class GeneralMANOVATests: XCTestCase {
    func testTwoResponsesAcrossTwoGroups() throws {
        var book = Workbook(name: "MANOVA", sheets: [])
        let id = try book.addSheet(name: "Data", columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: [0,2,0,2,2,4,2,4].map(Cell.number)),
            Column(id: "C2", name: "Z", kind: .numeric, values: [0,0,2,2,0,0,2,2].map(Cell.number)),
            Column(id: "C3", name: "A", kind: .text, values: ["a","a","a","a","b","b","b","b"].map(Cell.text))
        ])
        let command = "MANOVA C1-C2 = A;\nSSCP;\nPARTIAL;\nEIGEN;\nNOUNIVARIATE."
        let out = try SessionCommands.execute(command, workbook: book, sheetID: id)
        XCTAssertNil(out.issue)
        let tables = try XCTUnwrap(out.reports.first?.minitabTables)
        let rows = try XCTUnwrap(tables.first?.rows)
        for (row, expected) in zip(rows, [0.5,1,0.5,1]) {
            XCTAssertEqual(try XCTUnwrap(row[1].number), expected, accuracy: 1e-12)
        }
        XCTAssertEqual(try XCTUnwrap(rows[0][2].number), 2.5, accuracy: 1e-12)
        XCTAssertEqual(rows[3][2], .missing)
        XCTAssertFalse(tables.contains { $0.title?.hasPrefix("Дисперсионный анализ для") == true })
        XCTAssertEqual(tables.last?.rows[0][2].number ?? -1, 0, accuracy: 1e-12)
        book.sheets[0].columns[1].values = book.sheets[0].columns[0].values
        let bad = try SessionCommands.execute(command, workbook: book, sheetID: id)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.workbook, book)
    }
}
