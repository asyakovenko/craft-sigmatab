import Foundation
import XCTest
@testable import SigmaCore

final class CoxRegressionTests: XCTestCase {
    func testPublishedFixedAndCountingProcessFitsThroughSession() throws {
        let fixed = try run("LarynxCancer", """
            COXREGRESSION;
              RESPONSE C2;
              CENSOR C4;
              CONTINUOUS C3;
              CATEGORICAL C1;
              COEFFICIENT C5;
              SECOEFFICIENT C6;
              LOGLIKELIHOOD C7;
              SCOVARIANCES M1;
              TPHTEST;
              IDENTITY;
              STETIME C8;
              GSURVIVAL;
              KPREDICTORS 60 'I';
              KPREDICTORS 60 'IV'.
            """)
        try verify(fixed, coefficients: "C5", errors: "C6", likelihood: "C7",
                   estimates: [0.019031101880, 0.140040153760, 0.642381727479, 1.705979609913],
                   standardErrors: [0.014258418093, 0.462486098061, 0.356110557576, 0.421913330722],
                   logLikelihood: -187.707364927454)
        let fit = try XCTUnwrap(fixed.reports.first?.coxRegression)
        XCTAssertEqual(fit.events, 50)
        XCTAssertEqual(fit.censored, 40)
        XCTAssertEqual(try XCTUnwrap(fit.pseudoRSquared), 0.1865, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(fit.proportionalHazards.last).test.statistic, 4.6098081026, accuracy: 1e-7)
        let stageIV = try XCTUnwrap(fit.survival.last)
        XCTAssertEqual(try XCTUnwrap(stageIV.points.last(where: { $0.time <= 1 })).value, 0.64167071, accuracy: 1e-8)
        let counting = try run("BoneMarrow", """
            COXREGRESSION;
              CPIF;
              RESPONSE C4;
              ENTRYTIME C3;
              CENSOR C5;
              CVALUE 'Yes';
              CATEGORICAL C2 C6 C7;
              CASEID C1;
              MARRESIDUALS C11;
              COEFFICIENT C8;
              SECOEFFICIENT C9;
              LOGLIKELIHOOD C10.
            """)
        try verify(counting, coefficients: "C8", errors: "C9", likelihood: "C10",
                   estimates: [-0.793225439012, -0.033231720312, -1.003505196995, -0.695865178392],
                   standardErrors: [0.321499192561, 0.325002534616, 0.332146825263, 0.274926962947],
                   logLikelihood: -358.601061364546)
        let process = try XCTUnwrap(counting.reports.first?.coxRegression)
        XCTAssertEqual(process.designRows, 256)
        XCTAssertEqual(process.omitted, 1)
        XCTAssertEqual(process.events, 83)
        XCTAssertEqual(process.diagnostics.count, 137)
        XCTAssertEqual(process.diagnostics.reduce(0) { $0 + $1.martingale }, 0, accuracy: 1e-7)
    }

    func testScoreSelectionAndClusterRobustCovariance() throws {
        let selected = try run("LarynxCancer", """
            COXREGRESSION;
              RESPONSE C2;
              CENSOR C4;
              CONTINUOUS C3;
              CATEGORICAL C1;
              FORWARD;
              AENTER 0.05;
              TMSDETAILS;
              FULL;
              GARJAS C1;
              GVARIABLE C3.
            """)
        let fit = try XCTUnwrap(selected.reports.first?.coxRegression)
        XCTAssertEqual(fit.selectionSteps.count, 2)
        XCTAssertEqual(fit.selectionSteps.last?.terms, ["Stage"])
        XCTAssertEqual(fit.coefficients.count, 3)
        XCTAssertEqual(fit.logLikelihood, -188.620790710737, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(fit.selectionSteps.last?.p), 4.2836695440646274e-05, accuracy: 1e-10)
        XCTAssertEqual(fit.diagnosticPlots.map(\.kind), [.arjas, .martingale])
        let arjas = try XCTUnwrap(fit.diagnosticPlots.first)
        XCTAssertEqual(arjas.series.compactMap { $0.points.last?.x }.reduce(0, +), 50, accuracy: 1e-10)
        XCTAssertEqual(arjas.series.compactMap { $0.points.last?.y }.reduce(0, +), 50, accuracy: 1e-10)
        let null = try run("LarynxCancer", """
            COXREGRESSION;
              RESPONSE C2;
              CENSOR C4;
              CONTINUOUS C3;
              CATEGORICAL C1;
              FORWARD;
              AENTER 0.000001.
            """)
        let unselected = try XCTUnwrap(null.reports.first?.coxRegression)
        XCTAssertTrue(unselected.coefficients.isEmpty)
        XCTAssertEqual(unselected.logLikelihood, -196.863479861645, accuracy: 1e-7)

        let clustered = try run("BoneMarrow", """
            COXREGRESSION;
              CPIF;
              RESPONSE C4;
              ENTRYTIME C3;
              CENSOR C5;
              CVALUE 'Yes';
              CATEGORICAL C2 C6 C7;
              CASEID C1;
              CLUSTERID C1.
            """)
        let robust = try XCTUnwrap(clustered.reports.first?.coxRegression)
        let errors = [0.331133219031, 0.335676236776, 0.411473092703, 0.280852288531]
        for (coefficient, expected) in zip(robust.coefficients, errors) {
            XCTAssertEqual(coefficient.error, expected, accuracy: 1e-7)
        }
        XCTAssertEqual(try XCTUnwrap(robust.diagnostics.first).martingale, -0.946103488829, accuracy: 1e-7)
        XCTAssertEqual(robust.goodness.map(\.name), [CoxRegression.TermTest.wald.rawValue, CoxRegression.TermTest.score.rawValue])
        XCTAssertEqual(try XCTUnwrap(robust.goodness.first).statistic, 38.153418566590, accuracy: 1e-7)
    }

    private func run(_ sample: String, _ syntax: String) throws -> SessionCommands.Result {
        let directory = ProcessInfo.processInfo.environment["MINITAB_COX_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/cox-regression"
        let url = URL(fileURLWithPath: directory).appendingPathComponent(sample + ".MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide \(sample).MWX") }
        let book = try WorkbookReading.read(url)
        let result = try SessionCommands.execute(syntax, workbook: book, sheetID: book.sheets[0].id)
        if let issue = result.issue { throw SigmaError.invalid(issue) }
        return result
    }

    private func verify(_ execution: SessionCommands.Result, coefficients: String, errors: String, likelihood: String,
                        estimates: [Double], standardErrors: [Double], logLikelihood: Double) throws {
        func stored(_ id: String) throws -> [Double] {
            try XCTUnwrap(execution.worksheet.columns.first { $0.id == id }).sampleNumbers.compactMap { $0 }
        }
        for (id, reference) in [(coefficients, estimates), (errors, standardErrors)] {
            let actual = try stored(id)
            XCTAssertEqual(actual.count, reference.count)
            for (value, expected) in zip(actual, reference) { XCTAssertEqual(value, expected, accuracy: 1e-7) }
        }
        XCTAssertEqual(try XCTUnwrap(stored(likelihood).last), logLikelihood, accuracy: 1e-7)
        let project = SigmaProject(workbook: execution.workbook, runs: execution.reports)
        XCTAssertFalse(project.isOutdated(try XCTUnwrap(project.runs.first)))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }
}
