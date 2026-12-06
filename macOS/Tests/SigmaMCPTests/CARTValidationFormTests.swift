import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class CARTValidationFormTests: XCTestCase {
    func testWorksheetIDsFromTheFormRunAndStoreValidationAssignments() throws {
        let testLabel = Cell.text("O'Neil; test #2")
        let rows = 0..<12
        let sheet = Worksheet(id: 1, name: "CART", rowCount: rows.count, columns: [
            Column(id: "C1", name: "Y", kind: .numeric, values: rows.map { .number(Double($0)) }),
            Column(id: "C2", name: "X", kind: .numeric, values: rows.map { .number(Double($0)) }),
            Column(id: "C3", name: "Set", kind: .text,
                   values: rows.map { $0.isMultiple(of: 3) ? testLabel : .text("Train") }),
            Column(id: "C4", name: "sample_id", kind: .numeric, values: rows.map { .number(Double($0 % 3 + 1)) }),
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])

        let fixedFolds = try XCTUnwrap(CARTRegressionWindow.Validation.foldIDs.clauses(
            folds: 10, fraction: 0.3, column: "C4", level: nil))
        let fixedTest = try XCTUnwrap(CARTRegressionWindow.Validation.testIDs.clauses(
            folds: 10, fraction: 0.3, column: "C3", level: testLabel))
        XCTAssertEqual(fixedFolds, ["CVTEST C4"])
        XCTAssertEqual(fixedTest, ["TEST C3 'O''Neil; test #2'"])
        XCTAssertNil(CARTRegressionWindow.Validation.testIDs.clauses(
            folds: 10, fraction: 0.3, column: "C3", level: nil))
        let destination = try XCTUnwrap(CARTRegressionWindow.sampleDestination(in: sheet))
        XCTAssertEqual(destination, "Sample_Id_2")

        for (validation, sample) in [(fixedFolds, sheet.columns[3].values),
                                     (fixedTest, rows.map { .text($0.isMultiple(of: 3) ? "Test" : "Training") })] {
            let commands = ["RTREE", "RESPONSE C1", "CONTINUOUS C2"] + validation + ["SSAMPLE '\(destination)'"]
            let result = try SessionCommands.execute(commands.joined(separator: ";\n  ") + ".",
                                                     workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.reports.first?.worksheetID, sheet.id)
            XCTAssertEqual(Array(result.worksheet.columns.prefix(4)), sheet.columns)
            XCTAssertEqual(result.worksheet.columns.last?.name, destination)
            XCTAssertEqual(result.worksheet.columns.last?.values, sample)
        }
    }
}
