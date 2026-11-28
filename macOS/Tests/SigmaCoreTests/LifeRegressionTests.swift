import Foundation
import XCTest
@testable import SigmaCore

final class LifeRegressionTests: XCTestCase {
    func testPublishedIntervalWeibullFitAndWorksheetPredictions() throws {
        let path = ProcessInfo.processInfo.environment["MINITAB_LIFE_REGRESSION_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/regression-with-life-data"
        let sample = URL(fileURLWithPath: path).appendingPathComponent("JetEngineReliability.MWX")
        guard FileManager.default.fileExists(atPath: sample.path) else { throw XCTSkip("Provide JetEngineReliability.MWX.") }
        let workbook = try WorkbookReading.read(sample)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let execution = try SessionCommands.execute("""
            LREGRESSION C1 C2=C3 C4;
              SEND;
              FACTORS C3;
              WEIBULL;
              ESTIMATE C5 C6;
              PTILES 1 5;
              TIMES 240;
              CI;
              SURVPROBABILITY C13;
              CLSURVPROBABILITY C14 C15;
              PERCENTILE C7;
              SEPERCENTILE C8;
              CLPERCENTILE C9 C10;
              COEFFICIENT C11;
              SECOEFFICIENT C12;
              VCCOEFFICIENT M1;
              LOGLIKELIHOOD K1;
              SPPLOT.
            """, workbook: workbook, sheetID: sheet.id)
        guard execution.issue == nil else { return XCTFail(execution.issue ?? "") }
        func numbers(_ id: String) throws -> [Double?] {
            try XCTUnwrap(execution.worksheet.columns.first { $0.id == id }).sampleNumbers
        }
        let coefficients = try numbers("C11")
        for (actual, reference) in zip(coefficients, [6.6873108374, -0.7056427180, -0.0565898692, 5.7928604843]) {
            XCTAssertEqual(try XCTUnwrap(actual), reference, accuracy: 1e-7)
        }
        XCTAssertEqual(coefficients.count, 4)
        let errors = try numbers("C12")
        XCTAssertEqual(try XCTUnwrap(errors.last ?? nil), 1.079802994, accuracy: 1e-7)
        let predictions = try numbers("C7")
        XCTAssertEqual(predictions.count, 12)
        XCTAssertEqual(try XCTUnwrap(predictions[0]), 134.910566680, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(numbers("C8")[0]), 17.657396684, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(numbers("C9")[0]), 104.385170493, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(numbers("C10")[0]), 174.362516398, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(execution.worksheet.constants?[1]?.value), -88.282073412, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(numbers("C13")[0]), 0.753732, accuracy: 5e-7)
        XCTAssertEqual(try XCTUnwrap(numbers("C14")[0]), 0.495880, accuracy: 5e-7)
        XCTAssertEqual(try XCTUnwrap(numbers("C15")[0]), 0.892300, accuracy: 5e-7)
        let project = SigmaProject(workbook: execution.workbook, runs: execution.reports)
        let run = try XCTUnwrap(project.runs.first)
        XCTAssertFalse(project.isOutdated(run))
        let fit = try XCTUnwrap(run.lifeRegression)
        XCTAssertNil(fit.diagnosticIssue)
        XCTAssertEqual(fit.graphs[.standardized]?.count, 15)
        XCTAssertEqual(try XCTUnwrap(fit.adjustedAndersonDarling), 26.470, accuracy: 0.0005)
        XCTAssertFalse(try XCTUnwrap(fit.confidenceBands[.standardized]).isEmpty)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }
}
