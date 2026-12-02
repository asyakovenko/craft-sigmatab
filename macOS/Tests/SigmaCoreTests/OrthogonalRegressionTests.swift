import XCTest
@testable import SigmaCore

final class OrthogonalRegressionTests: XCTestCase {
    func testHorizontalLineMissingPairAndVerticalLine() throws {
        var book = Workbook(name:"OREG",sheets:[])
        let id = try book.addSheet(name:"Pairs",columns:[
            Column(id:"C1",name:"X",kind:.numeric,values:[-2,-1,0,1,2,3].map(Cell.number)),
            Column(id:"C2",name:"Y",kind:.numeric,values:[1,0,-2,0,1].map(Cell.number) + [.missing])
        ])
        let source = "OREG Y X;\nVARRATIO 2;\n"
        let fit = try SessionCommands.execute(source + "SCOEFFICIENT C3;\nSRESIDUALS C4;\nPREDICT 4;\nSPREDICT C5.",workbook:book,sheetID:id)
        XCTAssertNil(fit.issue)
        XCTAssertEqual(try XCTUnwrap(fit.worksheet.columns.dropFirst(2).first).values.prefix(2), [.number(0),.number(0)])
        XCTAssertEqual(fit.worksheet.columns[3].values.last,.missing)
        XCTAssertEqual(fit.worksheet.columns[4].values.first,.number(0))
        let vertical = try SessionCommands.execute("OREG X Y;\nVARRATIO 0.5;\nSXFIT C3.",workbook:book,sheetID:id)
        XCTAssertNotNil(vertical.issue)
        XCTAssertEqual(vertical.workbook,book)
        let duplicate = try SessionCommands.execute(source + "SXFIT C3;\nSYFIT C3.",workbook:book,sheetID:id)
        XCTAssertNotNil(duplicate.issue)
        XCTAssertEqual(duplicate.workbook,book)
    }
}
