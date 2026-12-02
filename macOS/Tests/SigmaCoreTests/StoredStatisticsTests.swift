import XCTest
@testable import SigmaCore

final class StoredStatisticsTests: XCTestCase {
    func testGroupedColumnsAndExpansion() throws {
        let book = try DelimitedWorkbook.read(Data("Group,X,Y\nB,1,5\nA,3,2\nB,,4\nA,7,8".utf8), name: "Samples")
        let script = "STATS C2 C3;\nBY C1;\nGVALUES C4;\nMEAN C5 C6;\nNMISS C7 C8."
        let result = try SessionCommands.execute(script, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let columns = result.worksheet.columns
        XCTAssertEqual(Array(try XCTUnwrap(columns.first { $0.id == "C4" }).values.prefix(2)), [.text("A"),.text("B")])
        XCTAssertEqual(columns[4].sampleNumbers, [5,1])
        XCTAssertEqual(columns[5].sampleNumbers, [5,4.5])
        XCTAssertEqual(columns[6].sampleNumbers, [0,1])
        let expanded = try SessionCommands.execute("STATS C2;\nBY C1;\nEXPAND;\nMEAN C5.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(expanded.issue)
        XCTAssertEqual(expanded.worksheet.columns.last?.sampleNumbers, [1,5,1,5])
        let bad = try SessionCommands.execute("STATS C2 C3;\nMEAN C4.", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNotNil(bad.issue)
        XCTAssertEqual(bad.worksheet.columns, book.sheets[0].columns)
    }
}
