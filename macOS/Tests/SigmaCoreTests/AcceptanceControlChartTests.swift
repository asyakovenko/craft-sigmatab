import XCTest
@testable import SigmaCore

final class AcceptanceControlChartTests: XCTestCase {
    func testOneSidedLimitsAndMultipleVariables() throws {
        let book = try DelimitedWorkbook.read(Data("A,B\n1,5\n3,6\n5,9\n9,10".utf8), name: "Data")
        func run(_ text: String) throws -> SessionCommands.Result {
            try SessionCommands.execute(text, workbook: book, sheetID: book.sheets[0].id)
        }
        let r = try run("AXRCHART C1 C2 2;\nUSPEC 8 20;\nPOSPEC 1.")
        XCTAssertNil(r.issue)
        XCTAssertEqual(r.reports.count, 2)
        let row = try XCTUnwrap(r.reports.first?.minitabTables?.first?.rows.first)
        XCTAssertEqual(row[2], .missing)
        XCTAssertNotNil(row[4].number)
        let lower = try run("AICHART C1;\nLSPEC 2;\nPOSPEC 1.")
        XCTAssertNil(lower.issue)
        XCTAssertEqual(lower.reports.first?.minitabTables?.first?.rows.first?[4], .missing)
        XCTAssertNotNil(try run("AXSCHART C1 2;\nUSPEC 1;\nLSPEC 2;\nPOSPEC 1.").issue)
        XCTAssertNotNil(try run("AICHART C1;\nUSPEC 8.").issue)
    }
}
