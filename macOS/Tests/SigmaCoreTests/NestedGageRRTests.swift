import XCTest
@testable import SigmaCore

final class NestedGageRRTests: XCTestCase {
    private func sample() throws -> Workbook {
        let folder = ProcessInfo.processInfo.environment["MINITAB_NESTED_GAGE_RR_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/nested-gage-rr"
        let sample = URL(fileURLWithPath: folder).appendingPathComponent("CeramicComponent.MWX")
        guard FileManager.default.fileExists(atPath: sample.path) else { throw XCTSkip("Provide CeramicComponent.MWX.") }
        return try WorkbookReading.read(sample)
    }

    func testCeramicComponentMatchesPublishedStudy() throws {
        let workbook = try sample()
        let result = try SessionCommands.execute("""
            NTGAGE;
              PARTS C1;
              OPERS C2;
              RESPONSE C3;
              SVARCOMP C4 C5;
              SSTUDYVAR C6 C7;
              SDISTINCT C8.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first?.gageRR)
        XCTAssertEqual(report.count, 60)
        XCTAssertEqual(report.partCount, 30)
        XCTAssertEqual(report.operatorCount, 3)
        XCTAssertEqual(report.repetitions, 2)
        XCTAssertTrue(report.isNested)
        XCTAssertEqual(report.full.map(\.source), [.operatorEffect, .nestedPart, .repeatability, .total])
        XCTAssertEqual(report.full.map(\.df), [2, 27, 30, 59])
        XCTAssertEqual(try XCTUnwrap(report.full.first?.p), 0.773, accuracy: 0.0005)
        XCTAssertEqual(report.components.count, 5)
        XCTAssertEqual(report.components[0].variance, 0.14601, accuracy: 0.000005)
        XCTAssertEqual(report.components[2].variance, 0)
        XCTAssertEqual(report.components[3].variance, 2.45079, accuracy: 0.000005)
        XCTAssertEqual(try XCTUnwrap(report.components[0].studyPercent), 23.71, accuracy: 0.005)
        XCTAssertTrue(report.charts.last?.signals.isEmpty == true)
        XCTAssertEqual(result.worksheet.columns[7].sampleNumbers, [5])
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testClassificationRiskWithOneAndTwoLimits() throws {
        let workbook = try sample()
        let cases = [
            ("USL 121", [0.028160731875, 0.034164223617, 0.108729747330, 0.046105408892]),
            ("LSL 117;\n  USL 121", [0.032916868069, 0.042620820146, 0.114632723449, 0.059789384401])
        ]
        for (limits, expected) in cases {
            let result = try SessionCommands.execute("""
                NTGAGE;
                  PARTS C1;
                  OPERS C2;
                  RESPONSE C3;
                  \(limits);
                  RISK.
                """, workbook: workbook, sheetID: workbook.sheets[0].id)
            XCTAssertNil(result.issue)
            let risk = try XCTUnwrap(result.reports.first?.gageRR?.risk)
            XCTAssertEqual(risk.jointFalseAccept, expected[0], accuracy: 1e-11)
            XCTAssertEqual(risk.jointFalseReject, expected[1], accuracy: 1e-11)
            XCTAssertEqual(try XCTUnwrap(risk.falseAcceptGivenBad), expected[2], accuracy: 1e-11)
            XCTAssertEqual(try XCTUnwrap(risk.falseRejectGivenGood), expected[3], accuracy: 1e-11)
        }
    }

    func testClassificationRiskNearPerfectMeasurementAndZeroNoise() {
        for gageSigma in [0.0, 1e-7, 0.01, 1, 1e4] {
            let risk = GageMisclassification.estimate(mean: 0, partSigma: 1, gageSigma: gageSigma, lower: nil, upper: 0)
            let expected = atan(gageSigma) / (2 * .pi)
            XCTAssertEqual(risk.jointFalseAccept, expected, accuracy: 1e-12)
            XCTAssertEqual(risk.jointFalseReject, expected, accuracy: 1e-12)
            XCTAssertEqual(risk.falseAcceptGivenBad ?? .nan, 2 * expected, accuracy: 1e-12)
            XCTAssertEqual(risk.falseRejectGivenGood ?? .nan, 2 * expected, accuracy: 1e-12)
        }
        let certain = GageMisclassification.estimate(mean: 5, partSigma: 0, gageSigma: 1, lower: nil, upper: 4)
        XCTAssertEqual(certain.jointFalseReject, 0)
        XCTAssertNil(certain.falseRejectGivenGood)
        XCTAssertEqual(certain.jointFalseAccept, 0.158655253931, accuracy: 1e-12)
    }
}
