import XCTest
@testable import SigmaCore

final class MatrixCommandTests: XCTestCase {
    func testRectangularTransposeAndDiagonalThroughSession() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n1,4\n2,5\n3,6\n".utf8), name: "Data")
        let sheet = book.sheets[0]
        let result = try SessionCommands.execute("""
            COPY C1-C2 M1.
            TRAN M1 M1.
            DIAGONAL M1 C3.
            DIAG C3 M2.
            DEFINE 1 4 3 M3.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let output = result.worksheet
        XCTAssertEqual(output.matrices?[1], [[1, 4], [2, 5], [3, 6]])
        XCTAssertEqual(output.matrices?[2], [[1, 0], [0, 5]])
        XCTAssertEqual(output.matrices?[3], Array(repeating: [1, 1, 1, 1], count: 3))
        XCTAssertEqual(output.columns.last?.values, [.number(1), .number(5), .missing])
        let invalid = try SessionCommands.execute("TRAN M1 C1.", workbook: result.workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, result.workbook)
    }

    func testNamesLabelsAndBothWorksheetDestinations() throws {
        let book = try DelimitedWorkbook.read(Data("Quarter,Liner,Valve\nQ1,25,109\nQ2,34,103\n".utf8), name: "Data")
        for destination in ["AFTER", "NEWWS \"Quarters\""] {
            let run = try SessionCommands.execute("TRAN C2-C3;\nVARNAMES C1;\n" + destination + ".",
                                                  workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(run.issue)
            let sheet = try XCTUnwrap(run.workbook.sheets.last)
            let output = Array(sheet.columns.suffix(3))
            XCTAssertEqual(output.map(\.name), ["Labels", "Q1", "Q2"])
            XCTAssertEqual(output[0].values, [.text("Liner"), .text("Valve")])
            XCTAssertEqual(output[1].values, [.number(25), .number(109)])
            XCTAssertEqual(output[2].values, [.number(34), .number(103)])
        }
    }
}
