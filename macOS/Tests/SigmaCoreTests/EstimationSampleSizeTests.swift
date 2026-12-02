import Foundation
import XCTest
@testable import SigmaCore

final class EstimationSampleSizeTests: XCTestCase {
    func testMinitabPublishedEstimatesAndStorage() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "Planning")
        let result = try SessionCommands.execute("""
        SSCI;
          NMEAN;
          SIGMA 22.5;
          MERROR 5;
          SESTIMATE C2.
        SSCI;
          BPROPORTION 0.2;
          SAMPLE 80.
        """, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        XCTAssertEqual(result.workbook.sheets.first?.columns.last?.values.first?.number, 81)
        let row = try XCTUnwrap(result.reports.last?.minitabTables?.first?.rows.first)
        XCTAssertEqual(row[0].number, 80)
        XCTAssertEqual(try XCTUnwrap(row[1].number), 0.0811409, accuracy: 5e-8)
        XCTAssertEqual(try XCTUnwrap(row[2].number), 0.104369, accuracy: 5e-7)
    }

    func testInvalidOptionsPreserveStorage() throws {
        let book = try DelimitedWorkbook.read(Data("X\n1".utf8), name: "Planning")
        for options in ["NMEAN;\nSIGMA 3;\nLENGTH 2", "BPROPORTION 1", "PMEAN 2;\nITYPE 0.5"] {
            let result = try SessionCommands.execute("SSCI;\n" + options + ";\nSAMPLE 80;\nSESTIMATE C1.", workbook: book, sheetID: 0)
            XCTAssertNotNil(result.issue)
            XCTAssertEqual(result.workbook, book)
            XCTAssertTrue(result.reports.isEmpty)
        }
    }
}
