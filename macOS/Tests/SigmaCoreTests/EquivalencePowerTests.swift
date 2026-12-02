import Foundation
import XCTest
@testable import SigmaCore

final class EquivalencePowerTests: XCTestCase {
    func testPublishedPowerForFourDesigns() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "TOST")
        for (design,limit,sigma,effect,inputs,n,expected) in [
            ("TOST 1",0.42,0.332,0.3,"POWER 0.8",49,0.802154),
            ("TOST 2",1.0,0.41,0.9,"POWER 0.9",289,0.900360),
            ("TOST 0",0.5,0.42,0.2,"SAMPLE 14",14,0.811858),
            ("TOST 2;\nCROSSOVER",0.425,0.088,0.4,"POWER 0.9",107,0.900500)] {
            let command = "POWER;\n\(design);\nLLIMIT \(-limit);\nULIMIT \(limit);\nSIGMA \(sigma);\nDIFFERENCE \(effect);\n\(inputs);\nSSAMPLE C2."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: 0)
            XCTAssertNil(result.issue)
            let row = try XCTUnwrap(result.reports.first?.minitabTables?.first?.rows.first)
            XCTAssertEqual(result.workbook.sheets.first?.columns.last?.values.first?.number, Double(n))
            XCTAssertEqual(try XCTUnwrap(row.last?.number),expected,accuracy: 5e-7)
        }
    }

    func testRatioInverseAndBothLimits() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "Ratios")
        let result = try SessionCommands.execute("POWER;\nTOST 2;\nRATIO;\nSIGMA 0.2;\nSAMPLE 40;\nPOWER 0.8;\nLLIMIT 0.8;\nULIMIT 1.25.", workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let rows = try XCTUnwrap(result.reports.first?.minitabTables?.first?.rows)
        XCTAssertEqual(rows.count, 2)
        let roots = try rows.map { try XCTUnwrap($0.first?.number) }
        XCTAssertLessThan(roots[0],1)
        XCTAssertEqual(roots[0]*roots[1],1,accuracy: 1e-10)
        for row in rows { XCTAssertEqual(try XCTUnwrap(row.last?.number),0.8,accuracy: 1e-10) }
    }
}
