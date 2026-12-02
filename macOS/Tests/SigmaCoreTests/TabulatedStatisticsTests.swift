import XCTest
@testable import SigmaCore

final class TabulatedStatisticsTests: XCTestCase {
    func testDisplayedMissingCategoryAndPercentagesWithHiddenMargins() throws {
        let book = try DelimitedWorkbook.read(Data("Group,Shift,Height\nA,Day,1\nA,Night,3\nA,,5\nB,Day,7".utf8), name: "Table")
        let sheet = book.sheets[0]
        for includeMissing in [false, true] {
            let command = "TABLES C1 C2;\nLAYOUT 1 1;\nCOUNTS;\nROWPERCENTS;\nMEANS C3;\nNOALL;\nDMISSING C2"
                + (includeMissing ? ";\nCMISSING C2." : ".")
            let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let tables = try XCTUnwrap(result.reports.first?.minitabTables)
            let day = try XCTUnwrap(tables[0].headers.firstIndex(of: "Day"))
            let missing = try XCTUnwrap(tables[0].headers.firstIndex(of: Cell.missing.text))
            XCTAssertFalse(tables[0].headers.contains("Всего"))
            XCTAssertEqual(tables[0].rows[0][missing], .number(1))
            XCTAssertEqual(tables[1].rows[0][day].number!, includeMissing ? 100 / 3.0 : 50, accuracy: 1e-10)
            XCTAssertEqual(tables[1].rows[0][missing].number != nil, includeMissing)
            XCTAssertEqual(tables[2].rows[0][day], .number(1))
        }
    }
}
