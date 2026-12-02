import XCTest
@testable import SigmaCore

final class ControlBoxCoxTests: XCTestCase {
    func testStorageAndSubgroupLayouts() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Group\n1,2,a\n3,5,a\n7,9,b\n10,14,b".utf8), name: "Data")
        func run(_ text: String) throws -> SessionCommands.Result {
            try SessionCommands.execute(text, workbook: book, sheetID: book.sheets[0].id)
        }
        let fixed = try run("BOXCOX;\nRSUB C1 C2;\nLAMBDA -1;\nSTORE C4 C5.")
        XCTAssertNil(fixed.issue)
        XCTAssertEqual(fixed.worksheet.columns.last?.values, [2,5,9,14].map { .number(1 / Double($0)) })
        let grouped = try run("BOXCOX C1 2.")
        let identifiers = try run("BOXCOX C1 C3.")
        XCTAssertNil(grouped.issue)
        XCTAssertNil(identifiers.issue)
        XCTAssertEqual(grouped.reports.first?.minitabTables, identifiers.reports.first?.minitabTables)
        XCTAssertNotNil(try run("BOXCOX C1 1;\nLAMBDA 0.").issue)
    }
}
