import XCTest
@testable import SigmaCore

final class CategoricalGoodnessTests: XCTestCase {
    func testPublishedTshirtSalesWithProbabilitiesAndHistoricalCounts() throws {
        let csv = "Size,Proportions,Counts\nSmall,0.1,25\nMedium,0.2,41\nLarge,0.4,91\nExtra Large,0.3,68"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Sales")
        for expected in ["PROPORTIONS C2", "COUNTS 1 2 4 3"] {
            let command = "TCHISQUARE;\nOBSERVED C3;\nLEVELS C1;\n" + expected + ";\nGBAR;\nGCHISQ;\nPARETO."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            let tables = try XCTUnwrap(result.reports.first?.minitabTables)
            XCTAssertEqual(tables[0].rows.map { $0[0].text }, ["Small","Medium","Large","Extra Large"])
            XCTAssertEqual(tables[0].rows.map { $0[3].number }, [22.5,45,90,67.5])
            XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][2].number), 0.6481481481481481, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][3].number), 0.8853267818237285, accuracy: 1e-12)
        }
    }

    func testRawCategoriesMissingValuesAndInvalidArguments() throws {
        let csv = "Category,ID\nB,1\nA,2\n,3\nB,4\nB,5"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Raw")
        let result = try SessionCommands.execute("TCHI C1.", workbook: book, sheetID: book.sheets[0].id)
        let table = try XCTUnwrap(result.reports.first?.minitabTables?.first)
        XCTAssertEqual(table.rows.map { $0[0].text }, ["A","B"])
        XCTAssertEqual(table.rows.map { $0[2].number }, [1,3])
        XCTAssertEqual(table.rows.map { $0[3].number }, [2,2])
        for command in ["TCHI C1;\nOBSE 1 3.", "TCHI;\nOBSE 1 3;\nPROP 0.4 0.4.", "TCHI;\nOBSE 1 3;\nLEVE 1."] {
            XCTAssertNotNil(try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id).issue)
        }
    }
}
