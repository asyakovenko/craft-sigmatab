import SigmaCore
import XCTest
@testable import CraftSigmaTab

@MainActor
final class CARTValidationFormTests: XCTestCase {
    func testPredictionOnlyPrefillsAnUnambiguousColumn() {
        let first = Column(id: "C1", name: "Age", kind: .numeric, values: [.number(20)])
        let second = Column(id: "C2", name: "AGE", kind: .numeric, values: [.number(60)])
        let blank = Column(id: "C3", name: " ", kind: .numeric, values: [.number(10)])
        XCTAssertEqual(CARTPredictionDialog.defaultColumn(named: "age", among: [first]), "C1")
        XCTAssertEqual(CARTPredictionDialog.defaultColumn(named: "Age", among: [first, second]), "")
        XCTAssertEqual(CARTPredictionDialog.defaultColumn(named: "Age", among: [second, first]), "")
        XCTAssertEqual(CARTPredictionDialog.defaultColumn(named: "Weight", among: [first]), "")
        XCTAssertEqual(CARTPredictionDialog.defaultColumn(named: " ", among: [blank]), "")
    }

    func testPredictionChecksDataLengthBeforeClosingDialog() {
        let x = Column(id: "C3", name: "X", kind: .numeric, values: [.number(1), .missing, .number(3)])
        var y = Column(id: "C1", name: "Y", kind: .numeric, values: [.number(2), .missing, .missing])
        let invalid = CARTPredictionDialog.columnRequest([x, y])
        XCTAssertNil(invalid.clauses)
        XCTAssertEqual(invalid.issue, "Выберите столбцы одинаковой длины. Число строк в C3 — 3, в C1 — 1.")
        y = Column(id: "C1", name: "Y", kind: .numeric, values: y.values, storedRowCount: 3)
        let valid = CARTPredictionDialog.columnRequest([x, y])
        XCTAssertNil(valid.issue)
        XCTAssertEqual(valid.clauses, ["CPREDICTORS C3 C1"])
        let empty = Column(id: "C4", name: "Z", kind: .numeric, values: [.missing])
        XCTAssertNil(CARTPredictionDialog.columnRequest([empty]).clauses)
    }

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
