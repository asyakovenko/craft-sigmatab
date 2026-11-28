import Foundation
import XCTest
@testable import SigmaCore

final class WarrantyPredictionTests: XCTestCase {
    func testPublishedCompressorForecastAndStorage() throws {
        let root = ProcessInfo.processInfo.environment["MINITAB_RELIABILITY_SAMPLES_ROOT"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components"
        let sample = URL(fileURLWithPath: root, isDirectory: true)
            .appendingPathComponent("warranty-prediction/CompressorFailures_preprocess.MWX")
        guard FileManager.default.fileExists(atPath: sample.path) else {
            throw XCTSkip("Provide the published CompressorFailures_preprocess sample.")
        }
        let book = try WorkbookReading.read(sample)
        let sheet = try XCTUnwrap(book.sheets.first)
        let outcome = try SessionCommands.execute("""
            WPREDICTIONS C14 C15;
              FREQUENCY C16;
              WEIBULL;
              PRODUCTION 1000;
              SPFAILURES C17;
              SCLFAILURES C18 C19.
            """, workbook: book, sheetID: sheet.id)
        guard outcome.issue == nil else { return XCTFail(outcome.issue ?? "") }
        XCTAssertEqual(outcome.reports.count, 1)
        let report = try XCTUnwrap(outcome.reports.first?.warrantyPrediction)
        XCTAssertEqual(report.shipped, 12_000)
        XCTAssertEqual(report.observed, 69)
        XCTAssertEqual(report.atRisk, 11_931)
        XCTAssertEqual(report.omittedRows, 2)
        XCTAssertEqual(report.current.value, 68.5201, accuracy: 0.0002)
        XCTAssertEqual(report.forecast.map(\.potential), [12_931, 13_931, 14_931, 15_931, 16_931])
        let results = outcome.worksheet.columns.suffix(3).map(\.sampleNumbers)
        XCTAssertEqual(results.map(\.count), [5, 5, 5])
        for (values, reference) in zip(results, [
            [13.1073, 27.4930, 43.1798, 60.1892, 78.5416],
            [7.0000, 18.1933, 31.2722, 45.9516, 62.1373],
            [22.3660, 39.8678, 58.1271, 77.4449, 97.9488],
        ]) {
            for (actual, target) in zip(values, reference) {
                XCTAssertEqual(try XCTUnwrap(actual), target, accuracy: 0.0002)
            }
        }
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)

        let raw = try WorkbookReading.read(sample.deletingLastPathComponent().appendingPathComponent("CompressorFailures.MWX"))
        let rawSheet = try XCTUnwrap(raw.sheets.first)
        let direct = try SessionCommands.execute("""
            TWARRANTY C1-C13;
              STWDATA C14 C15 C16.
            WPREDICTIONS C14 C15;
              FREQUENCY C16;
              PRODUCTION 1000.
            """, workbook: raw, sheetID: rawSheet.id)
        XCTAssertNil(direct.issue)
        let transformed = try XCTUnwrap(direct.reports.first?.warrantyPrediction)
        XCTAssertEqual(transformed.forecast, report.forecast)
        XCTAssertEqual(transformed.current, report.current)
    }

    func testWarrantyLimitAndVariableShipmentsWithKnownExponentialModel() throws {
        let columns = [
            makeColumn(1, [4, 6, 2, 5, 6]),
            makeColumn(2, [nil, nil, 4, 5, 6]),
            makeColumn(3, [40, 10, 3, 2, 1]),
            makeColumn(4, [10]),
            makeColumn(5, [10, 0, 30]),
        ]
        let sheet = Worksheet(id: 1, name: "Гарантия", rowCount: 5, columns: columns)
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let script = """
            WPREDICTIONS C1 C2;
              FREQUENCY C3;
              EXPONENTIAL;
              ESTIMATES C4;
              PREDICT 3;
              PRODUCTION C5;
              WLENGTH 5;
              COST 250;
              UPCI;
              GPFPLOT;
              GPCPLOT;
              GCI
            """
        let outcome = try SessionCommands.execute(script + ";\n  SPCOST C6;\n  SCLFAILURES C7.", workbook: book, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let result = try XCTUnwrap(outcome.reports.first?.warrantyPrediction)
        XCTAssertEqual(result.observed, 6)
        XCTAssertEqual(result.atRisk, 40)
        XCTAssertEqual(result.forecast.map(\.potential), [50, 50, 80])
        func p(_ t: Double) -> Double { -expm1(-t / 10) }
        XCTAssertEqual(result.current.value, 3 * (p(4) - p(2)) + 40 * p(4) + 13 * p(5), accuracy: 1e-13)
        let expected = [50 * p(1), 40 * p(1) + 10 * p(2), 70 * p(1) + 10 * p(3)]
        for (row, estimate) in zip(result.forecast, expected) {
            XCTAssertEqual(row.failures.value, estimate, accuracy: 1e-13)
            XCTAssertEqual(try XCTUnwrap(row.cost?.value), 250 * estimate, accuracy: 1e-10)
            XCTAssertNil(row.failures.lower)
            XCTAssertGreaterThan(try XCTUnwrap(row.failures.upper), estimate)
        }
        XCTAssertEqual(outcome.worksheet.columns.suffix(2).map(\.sampleNumbers),
                       [result.forecast.map { $0.cost?.value }, result.forecast.map { $0.failures.upper }])

        let invalid = try SessionCommands.execute(script + ";\n  SPCOST C6;\n  SCLFAILURES C6.", workbook: book, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
        XCTAssertTrue(invalid.reports.isEmpty)
    }

    private func makeColumn(_ index: Int, _ numbers: [Double?]) -> Column {
        let cells = numbers.map { $0.map(Cell.number) ?? .missing }
        return Column(id: "C\(index)", name: "C\(index)", kind: .numeric,
                      values: cells + Array(repeating: .missing, count: 5 - cells.count), storedRowCount: cells.count)
    }
}
