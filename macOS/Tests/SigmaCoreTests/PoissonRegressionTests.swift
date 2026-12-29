import XCTest
@testable import SigmaCore

final class PoissonRegressionTests: XCTestCase {
    func testWeightedPoissonFinalStepAndExactCountResiduals() throws {
        func col(_ id: String, _ values: [Double]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
        }
        let fit = try PoissonRegression.fit(response: col("C1", [987301947, 955844775, 1025045754]),
            predictors: [col("C2", [0, 1, 2])], weights: col("C3", Array(repeating: 5.336197750668066e-6, count: 3)))
        XCTAssertEqual(fit.coefficients[1].estimate, 0.01907529391212622, accuracy: 1e-14)
        XCTAssertLessThan(fit.coefficients[1].p, 0.05)
        for (count, weight) in [(1e9, 1.0), (1e9, 0x1p72), (999990085.0, 1e23), (81.0, 0.1)] {
            let exact = try PoissonRegression.fit(response: col("C1", Array(repeating: count, count: 4)),
                predictors: [col("C2", [0, 1, 2, 3])], weights: col("C3", Array(repeating: weight, count: 4)))
            XCTAssertNil(exact.devianceRSquared)
            XCTAssertEqual(exact.goodnessOfFit.map(\.p), [1, 1])
            XCTAssertEqual(try exact.model.predict([.number(2)]).count, count)
        }
    }

    func testPoissonLogRateWaldAtDecisionBoundary() throws {
        // With two rates, z = log(b/a) / sqrt(1/a + 1/b).
        let csv = "X,Count\n0,56491193\n1,56512028"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Poisson")
        let command = "GZLM;\nPOISSON;\nRESPONSE C2;\nCONTINUOUS C1;\nTERMS C1."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let fit = try XCTUnwrap(result.reports.first?.poissonRegression)
        for p in [fit.coefficients[1].p, fit.tests[0].p] {
            XCTAssertEqual(p, 0.049999999999006006, accuracy: 2e-14)
            XCTAssertLessThan(p, 0.05)
        }
    }

    func testPublishedPoissonFitAndPredictionWithAllLinks() throws {
        let book = try resin()
        let sheet = book.sheets[0], columns = sheet.columns
        let expected: [(PoissonRegression.Link, Double, Double, Double, Double)] = [
            (.log, 253.2889723637, 72.1681678946, 67.5476886429, 77.1047027944),
            (.sqrt, 255.5047775140, 71.5636395576, 67.0268610462, 76.2489699258),
            (.identity, 257.6215900171, 70.9117170656, 66.4916482430, 75.3317858883),
        ]
        for (link, aic, mean, lower, upper) in expected {
            let result = try PoissonRegression.fit(response: columns[3], predictors: [columns[0], columns[2], columns[1]], link: link)
            XCTAssertEqual(result.observations.count, 36)
            XCTAssertEqual(result.aic, aic, accuracy: 1e-7)
            if link == .log {
                XCTAssertEqual(result.goodnessOfFit[0].statistic, 31.6072202, accuracy: 1e-6)
                XCTAssertEqual(result.goodnessOfFit[1].statistic, 31.2671302, accuracy: 1e-6)
                XCTAssertEqual(result.tests[0].statistic, 56.2855330, accuracy: 1e-6)
                XCTAssertEqual(result.observations[32].fitted, 58.1826400, accuracy: 1e-6)
            }
            let saved = try SigmaProject(workbook: book, runs: [result.report(in: sheet)]).encode()
            let restored = try SigmaProject.decode(saved)
            XCTAssertEqual(restored.runs.first?.poissonRegression, result)
            let model = try XCTUnwrap(restored.runs.first?.poissonRegression?.model)
            let prediction = try model.predict([.number(6), .number(115), .text("large")])
            XCTAssertEqual(prediction.count, mean, accuracy: 1e-6)
            XCTAssertEqual(prediction.lower, lower, accuracy: 1e-6)
            XCTAssertEqual(prediction.upper, upper, accuracy: 1e-6)
        }
    }

    func testGZLMPoissonMatchesPublishedInteractionAndAlignsStorage() throws {
        let book = try resin()
        let result = try SessionCommands.execute("""
            GZLM;
              POISSON;
              RESPONSE C4;
              CONTINUOUS C1 C3;
              CATEGORICAL C2;
              TERMS C1 C3 'Size of Screw' C3*'Size of Screw';
              FITS C6;
              RESIDUALS C7.
            """, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first?.poissonRegression)
        XCTAssertEqual(run.aic, 236.0477355921, accuracy: 1e-7)
        XCTAssertEqual(run.tests[0].statistic, 78.7698047552, accuracy: 1e-6)
        XCTAssertEqual(run.coefficients[4].estimate, 0.0028044824, accuracy: 1e-8)
        XCTAssertEqual(result.worksheet.columns[5].numbers[32], run.observations[32].fitted)
        XCTAssertEqual(result.worksheet.columns[6].numbers[32], run.observations[32].residual)
        XCTAssertEqual(result.lastColumnID, "C7")
    }

    func testGZLMBinomialAcceptsExplicitNonhierarchicalTermsAndPersistsThem() throws {
        guard let location = ProcessInfo.processInfo.environment["MINITAB_LOGISTIC_SAMPLES"] else {
            throw XCTSkip("MINITAB_LOGISTIC_SAMPLES is not set")
        }
        let original = try WorkbookReading.read(URL(fileURLWithPath: location).appending(path: "CerealPurchase.MWX"))
        let fit = try SessionCommands.execute("""
            GZLM;
              BINOMIAL;
              RESPONSE C1;
              CONTINUOUS C2;
              CATEGORICAL C3 C4;
              TERMS C2 C3*C4;
              NORMIT;
              CONFIDENCE 90.
            """, workbook: original, sheetID: 0)
        XCTAssertNil(fit.issue)
        let result = try XCTUnwrap(fit.reports.first?.binaryLogistic)
        XCTAssertEqual(result.model.link, .normit)
        XCTAssertEqual(result.model.confidence, 0.9)
        XCTAssertEqual(result.coefficients.count, 3)
        XCTAssertEqual(result.model.explicitTerms, [RegressionTerm(["C2"]), RegressionTerm(["C3", "C4"])])
        let project = try SigmaProject.decode(SigmaProject(workbook: original, runs: fit.reports).encode())
        let model = try XCTUnwrap(project.runs.first?.binaryLogistic?.model)
        let predicted = try model.predict([.number(30), .text("Yes"), .text("No")])
        XCTAssertTrue((0...1).contains(predicted.probability))
    }

    func testPoissonFrequenciesGiveTheSameFitAsRepeatedRowsAndRejectInvalidCounts() throws {
        func col(_ id: String, _ values: [Double]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
        }
        let response = col("C1", [2, 3, 5, 9]), x = col("C2", [0, 1, 2, 3]), frequency = col("C3", [1, 2, 3, 1])
        let weighted = try PoissonRegression.fit(response: response, predictors: [x], frequency: frequency)
        let repeated = try PoissonRegression.fit(response: col("C1", [2, 3, 3, 5, 5, 5, 9]),
                                                 predictors: [col("C2", [0, 1, 1, 2, 2, 2, 3])])
        XCTAssertEqual(weighted.coefficients[1].estimate, repeated.coefficients[1].estimate, accuracy: 1e-9)
        XCTAssertEqual(weighted.coefficients[1].standardError, repeated.coefficients[1].standardError, accuracy: 1e-9)
        XCTAssertEqual(weighted.goodnessOfFit[0].df, 5)
        XCTAssertThrowsError(try PoissonRegression.fit(response: col("C1", [1, -1, 2, 3]), predictors: [x]))
        XCTAssertThrowsError(try PoissonRegression.fit(response: response, predictors: [x], frequency: col("C3", [1, 1.5, 2, 1])))
    }

    private func resin() throws -> Workbook {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_POISSON_SAMPLES"] else {
            throw XCTSkip("MINITAB_POISSON_SAMPLES is not set")
        }
        return try WorkbookReading.read(URL(fileURLWithPath: folder).appending(path: "ResinDefects.MWX"))
    }
}
