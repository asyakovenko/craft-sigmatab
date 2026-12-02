import XCTest
@testable import SigmaCore

final class SymmetryPlotTests: XCTestCase {
    func testEvenOddMissingAndTiedValues() throws {
        let data = "Even,Odd,Tied\n1,0,3\n3,1,3\n5,,3\n11,5,3\n,6,3\n,10,3"
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Samples")
        let result = try SessionCommands.execute("SYMP C1-C3;\nTITLE \"Symmetry\".", workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.map(\.title), Array(repeating:"Symmetry",count:3))
        let points = result.reports.compactMap { $0.minitabTables?.first?.rows }
        XCTAssertEqual(points, [[[.number(1),.number(1)],[.number(7),.number(3)]],
                                [[.number(1),.number(4)],[.number(5),.number(5)]],
                                Array(repeating:[.number(0),.number(0)],count:3)])
    }
}
