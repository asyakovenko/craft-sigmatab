import XCTest
@testable import SigmaCore

final class BinaryLogisticTests: XCTestCase {
    func testStepwiseUsesCenteredScoreOnBothSidesOfEntryThreshold() throws {
        for (n, a, b, count) in [(1_000_000_000, 204104460, 204139789, 1),
                                 (2_000_000_000, 473332157, 473384845, 0)] {
            let csv = "X,Y,N\n0,\(a),\(n)\n1,\(b),\(n)"
            let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Stepwise")
            let command = "GZLM;\nBINOMIAL;\nRESPONSE C2 C3;\nCONTINUOUS C1;\nSTEPWISE;\nAENTER 0.05."
            let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.reports.first?.binaryLogistic?.model.predictors.count, count)
        }
    }

    func testLargeFrequencyPearsonAtItsMean() throws {
        func col(_ id: String, _ values: [Double]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
        }
        let fit = try BinaryLogistic.fit(response: col("C1", [1, 0, 1, 0]),
            frequency: col("C2", [689993, 1310007, 691857, 1308143]), predictors: [col("C3", [0, 0, 1, 1])])
        let pearson = fit.goodnessOfFit[1]
        XCTAssertEqual(pearson.df, 3_999_998)
        XCTAssertEqual(pearson.statistic, 4_000_000, accuracy: 1e-7)
        XCTAssertEqual(pearson.p, 0.4996238736224611, accuracy: 1e-10)
    }

    func testGroupedLogitWaldAtDecisionBoundary() throws {
        // The odds ratio is (c*b)/(a*d) with SE(log OR)² = 1/a + 1/b + 1/c + 1/d.
        let csv = "X,Events,Trials\n0,140588463,1000000000\n1,140618932,1000000000"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Logit")
        let command = "GZLM;\nBINOMIAL;\nRESPONSE C2 C3;\nCONTINUOUS C1;\nTERMS C1."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let fit = try XCTUnwrap(result.reports.first?.binaryLogistic)
        for p in [fit.coefficients[1].p, fit.tests[0].p] {
            XCTAssertEqual(p, 0.04999999999986226, accuracy: 2e-14)
            XCTAssertLessThan(p, 0.05)
        }
    }

    func testCerealPurchaseMatchesPublishedFit() throws {
        let workbook = try sample("CerealPurchase")
        let sheet = workbook.sheets[0]
        let result = try BinaryLogistic.fit(response: sheet.columns[0], predictors: Array(sheet.columns.dropFirst()), confidence: 0.90)
        XCTAssertEqual(result.observations.count, 71)
        XCTAssertEqual(result.events, 22)
        XCTAssertEqual(result.model.event, .number(1))
        XCTAssertEqual(result.coefficients[0].estimate, -3.0159310323, accuracy: 1e-7)
        XCTAssertEqual(result.coefficients[1].estimate, 0.0137435558, accuracy: 1e-7)
        XCTAssertEqual(result.coefficients[2].standardError, 0.8564982549, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(result.coefficients[2].oddsRatio), 4.190202078, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(result.coefficients[3].oddsRatio), 2.81283584, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(result.coefficients[3].oddsInterval?.lower), 1.0981867, accuracy: 1e-6)
        XCTAssertEqual(result.tests[0].statistic, 8.79, accuracy: 0.01)
        XCTAssertEqual(result.aic, 84.7664843827, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(result.aicc), 85.37, accuracy: 0.01)
        XCTAssertEqual(result.bic, 93.82, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(result.devianceRSquared), 0.1266, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(result.adjustedDevianceRSquared), 0.0925, accuracy: 0.00005)
        XCTAssertEqual(result.auc, 0.7333024119, accuracy: 1e-8)
        XCTAssertEqual(result.goodnessOfFit.count, 3)
        XCTAssertEqual(result.goodnessOfFit[0].statistic, 76.7664843827, accuracy: 1e-6)
        XCTAssertEqual(result.goodnessOfFit[1].statistic, 76.1069019269, accuracy: 1e-6)
        XCTAssertEqual(result.goodnessOfFit[2].statistic, 5.57875672, accuracy: 1e-5)
        XCTAssertEqual(result.goodnessOfFit[2].df, 8)
        XCTAssertEqual(try XCTUnwrap(result.observations[49].standardizedResidual), 2.40313927, accuracy: 1e-6)
    }

    func testCreditSurveyPredictionUsesInteractionsAndSavedCovariance() throws {
        let workbook = try sample("CreditSurvey")
        let columns = workbook.sheets[0].columns
        let cash = columns[3], income = columns[4]
        let result = try BinaryLogistic.fit(response: columns[5], predictors: [cash, income],
            additionalTerms: [RegressionTerm([cash.id, cash.id]), RegressionTerm([cash.id, income.id])])
        XCTAssertEqual(result.observations.count, 27)
        XCTAssertNil(result.coefficients[1].oddsRatio)
        let run = AnalysisRun(title: "Logistic", worksheet: "CreditSurvey", inputs: [], metrics: [], binaryLogistic: result)
        let project = try SigmaProject.decode(SigmaProject(workbook: workbook, runs: [run]).encode())
        let prediction = try XCTUnwrap(project.runs[0].binaryLogistic).model.predict([.number(75), .number(10_000)])
        XCTAssertEqual(prediction.probability, 0.9988700275, accuracy: 1e-8)
        XCTAssertEqual(prediction.standardError, 0.0055833047, accuracy: 1e-8)
        XCTAssertEqual(prediction.interval.lower, 0.051617456, accuracy: 1e-7)
        XCTAssertEqual(prediction.interval.upper, 0.999999930, accuracy: 1e-8)
    }

    func testGroupedAndFrequencyCountsHaveSameEstimatesAndRejectSeparation() throws {
        func numbers(_ id: String, _ values: [Double]) -> Column {
            Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
        }
        let dose = numbers("C1", [1, 2, 3])
        let events = numbers("C2", [2, 4, 7])
        let trials = numbers("C3", [10, 10, 10])
        let grouped = try BinaryLogistic.fit(response: events, trials: trials, predictors: [dose])
        let result = try BinaryLogistic.fit(response: numbers("C2", [1, 0, 1, 0, 1, 0]),
            frequency: numbers("C3", [2, 8, 4, 6, 7, 3]), predictors: [numbers("C1", [1, 1, 2, 2, 3, 3])])
        let reversed = try BinaryLogistic.fit(response: numbers("C2", [1, 0, 1, 0, 1, 0]), event: .number(0),
            frequency: numbers("C3", [2, 8, 4, 6, 7, 3]), predictors: [numbers("C1", [1, 1, 2, 2, 3, 3])])
        XCTAssertEqual(grouped.events, 13)
        XCTAssertEqual(grouped.trials, 30)
        XCTAssertEqual(grouped.coefficients[1].estimate, result.coefficients[1].estimate, accuracy: 1e-9)
        XCTAssertEqual(grouped.coefficients[1].estimate, -reversed.coefficients[1].estimate, accuracy: 1e-9)
        XCTAssertEqual(grouped.auc, result.auc, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(grouped.goodnessOfFit.last?.statistic),
                       try XCTUnwrap(result.goodnessOfFit.last?.statistic), accuracy: 1e-9)
        XCTAssertEqual(result.goodnessOfFit.first?.df, 28)
        XCTAssertThrowsError(try BinaryLogistic.fit(response: numbers("C2", [0, 0, 1, 1]), predictors: [numbers("C1", [1, 2, 3, 4])]))
        XCTAssertThrowsError(try BinaryLogistic.fit(response: numbers("C2", [0, 0, 1, 1]), predictors: [numbers("C1", [1, 1, 1, 1])]))
        XCTAssertThrowsError(try BinaryLogistic.fit(response: numbers("C2", [2, 11, 7]), trials: trials, predictors: [dose]))
    }

    func testGZLMCrossValidationPredictsFromOtherFoldsAndPreservesRows() throws {
        let data = [(1, "A", 1), (1, "B", 2), (2, "A", 2), (2, "B", 3)].flatMap { fold, factor, events in
            (0..<4).map { index in "\(fold),\(factor),\(index < events ? 1 : 0),9" }
        }
        let csv = (["Fold,Factor,Outcome,Existing"] + data + ["1,,1,9"]).joined(separator: "\n")
        let workbook = try DelimitedWorkbook.read(Data(csv.utf8), name: "Fold validation")
        let sheet = workbook.sheets[0]
        let checked = try SessionCommands.execute("""
            GZLM;
              RESPONSE C3;
              BINOMIAL;
              CATEGORICAL C2;
              REVENT 1;
              CVTEST C1;
              CVFIT C4;
              SSAMPLE C5;
              CVRESID C6.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(checked.issue)
        let report = try XCTUnwrap(checked.reports.first)
        let probabilities = checked.worksheet.columns[3].values
        for (index, expected) in ([0.5, 0.75, 0.25, 0.5]).enumerated() {
            for row in (index * 4)..<(index * 4 + 4) {
                XCTAssertEqual(try XCTUnwrap(probabilities[row].number), expected, accuracy: 1e-9)
            }
        }
        XCTAssertEqual(probabilities.last, .missing)
        XCTAssertEqual(checked.worksheet.columns[4].values, Array(sheet.columns[0].values.dropLast()) + [.missing])
        let residuals = checked.worksheet.columns[5].values
        for row in data.indices {
            let observed = sheet.columns[2].values[row] == .number(1)
            let probability = try XCTUnwrap(probabilities[row].number)
            let expected = observed ? sqrt(-2 * log(probability)) : -sqrt(-2 * log1p(-probability))
            XCTAssertEqual(try XCTUnwrap(residuals[row].number), expected, accuracy: 1e-9)
        }
        XCTAssertEqual(residuals.last, .missing)
        let reopened = try SigmaProject.decode(SigmaProject(workbook: checked.workbook, runs: checked.reports).encode())
        XCTAssertEqual(reopened.workbook.sheets[0].columns[3].values, probabilities)
        XCTAssertEqual(reopened.workbook.sheets[0].columns[5].values, residuals)
        XCTAssertEqual(reopened.runs[0].binaryLogistic, report.binaryLogistic)

        let failed = try SessionCommands.execute("""
            GZLM;
              RESPONSE C3;
              BINOMIAL;
              CATEGORICAL C2;
              CVTEST C2;
              CVFIT C4.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(failed.issue)
        XCTAssertEqual(failed.worksheet.columns[3], sheet.columns[3])
    }

    func testGZLMCrossValidationResidualsUseBinomialTrials() throws {
        let csv = "Fold,Factor,Events,Trials\n1,A,2,10\n1,B,8,10\n2,A,4,10\n2,B,4,10"
        let workbook = try DelimitedWorkbook.read(Data(csv.utf8), name: "Grouped validation")
        let result = try SessionCommands.execute("""
            GZLM;
              RESPONSE C3 C4;
              BINOMIAL;
              CATEGORICAL C2;
              CVTEST C1;
              CVRESID C5.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        let residuals = try XCTUnwrap(result.worksheet.columns.last?.values)
        XCTAssertEqual(try XCTUnwrap(residuals[0].number), -1.352894835894023, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(residuals[1].number), 2.5876448238285494, accuracy: 1e-9)
    }

    func testGZLMCrossValidationScoresSeparatedFoldsWithWarnings() throws {
        for (firstB, secondB, trialsB, warning) in [(1, 0, 1, "Полное разделение"), (5, 5, 10, "Квазиполное разделение")] {
            let csv = "Fold,Factor,Events,Trials\n1,A,0,1\n1,B,\(firstB),\(trialsB)\n2,A,1,1\n2,B,\(secondB),\(trialsB)"
            let work = try DelimitedWorkbook.read(Data(csv.utf8), name: "Separated folds")
            let checked = try SessionCommands.execute("""
                GZLM;
                  RESPONSE C3 C4;
                  BINOMIAL;
                  CATEGORICAL C2;
                  CVTEST C1;
                  CVFIT C5;
                  CVRESID C6.
                """, workbook: work, sheetID: work.sheets[0].id)
            XCTAssertNil(checked.issue)
            let report = try XCTUnwrap(checked.reports.first)
            XCTAssertTrue(report.parameters.contains { $0.contains(warning) })
            let probabilities = checked.worksheet.columns[4].values
            XCTAssertGreaterThan(try XCTUnwrap(probabilities[0].number), 0.999)
            XCTAssertLessThan(try XCTUnwrap(probabilities[2].number), 0.001)
            if firstB == 5 {
                XCTAssertEqual(try XCTUnwrap(probabilities[1].number), 0.5, accuracy: 1e-10)
                XCTAssertEqual(try XCTUnwrap(probabilities[3].number), 0.5, accuracy: 1e-10)
            }
            XCTAssertTrue(checked.worksheet.columns[5].values.allSatisfy { $0.number?.isFinite == true })
            let reopened = try SigmaProject.decode(SigmaProject(workbook: checked.workbook, runs: checked.reports).encode())
            XCTAssertEqual(reopened.runs.first?.binaryLogistic, report.binaryLogistic)
            XCTAssertEqual(reopened.runs.first?.parameters, report.parameters)
        }
    }

    func testGZLMCrossValidationBoundsOutOfRangeExtrapolation() throws {
        let csv = "Fold,X,Events,Trials\n1,-100,2,10\n1,100,8,10\n2,-1,2,10\n2,1,8,10"
        let workbook = try DelimitedWorkbook.read(Data(csv.utf8), name: "Extrapolated validation")
        let result = try SessionCommands.execute("""
            GZLM;
              RESPONSE C3 C4;
              BINOMIAL;
              CONTINUOUS C2;
              CVTEST C1;
              CVFIT C5;
              CVRESID C6.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        guard result.issue == nil else { return }
        let probabilities = result.worksheet.columns[4].values
        let residuals = result.worksheet.columns[5].values
        XCTAssertEqual(probabilities[0], .number(1e-12))
        XCTAssertEqual(probabilities[1], .number(1 - 1e-12))
        for (row, observed, p) in [(0, 0.2, 1e-12), (1, 0.8, 1 - 1e-12)] {
            let half = 10 * (observed * log(observed / p) + (1 - observed) * log((1 - observed) / (1 - p)))
            let expected = copysign(sqrt(2 * half), observed - p)
            XCTAssertEqual(try XCTUnwrap(residuals[row].number), expected, accuracy: 1e-9)
        }
    }

    func testGZLMTestSetFitsTrainingOnlyAndStoresTestDiagnostics() throws {
        let csv = """
        Group,Factor,Events,Trials
        Fit,A,2,10
        Hold,A,9,10
        Fit,B,8,10
        Hold,B,1,10
        Fit,A,2,10
        Fit,B,8,10
        Hold,A,,10
        """
        let workbook = try DelimitedWorkbook.read(Data(csv.utf8), name: "Holdout")
        let command = """
            GZLM;
              RESPONSE C3 C4;
              BINOMIAL;
              CATEGORICAL C2;
              TEST C1 "Hold";
              FITS C5;
              RESIDUALS C6;
              SRESIDUALS C7;
              SSAMPLE C8.
            """
        let sheet = workbook.sheets[0]
        let checked = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(checked.issue)
        let fit = try XCTUnwrap(checked.reports.first?.binaryLogistic)
        XCTAssertEqual(fit.observations.map(\.row), [1, 3, 5, 6])
        XCTAssertEqual(fit.missing, 1)
        var testDeviance = 0.0
        for (row, expected) in [(1, 0.2), (3, 0.8)] {
            XCTAssertEqual(try XCTUnwrap(checked.worksheet.columns[4].values[row].number), expected, accuracy: 1e-9)
            let observed = row == 1 ? 0.9 : 0.1
            let deviance = 20 * (observed * log(observed / expected) + (1 - observed) * log((1 - observed) / (1 - expected)))
            testDeviance += deviance
            let residual = copysign(sqrt(deviance), observed - expected)
            XCTAssertEqual(try XCTUnwrap(checked.worksheet.columns[5].values[row].number), residual, accuracy: 1e-9)
            XCTAssertEqual(try XCTUnwrap(checked.worksheet.columns[6].values[row].number), residual / sqrt(1.5), accuracy: 1e-9)
        }
        let nullDeviance = 40 * (0.9 * log(0.9 / 0.5) + 0.1 * log(0.1 / 0.5))
        XCTAssertEqual(try XCTUnwrap(fit.testValidation?.devianceRSquared), 1 - testDeviance / nullDeviance, accuracy: 1e-9)
        let samples: [Cell] = ["Training", "Test", "Training", "Test", "Training", "Training"].map(Cell.text) + [.missing]
        XCTAssertEqual(checked.worksheet.columns[7].values, samples)
        XCTAssertEqual(checked.worksheet.columns[4].values.last, .missing)
        let reopened = try SigmaProject.decode(SigmaProject(workbook: checked.workbook, runs: checked.reports).encode())
        XCTAssertEqual(reopened.runs.first?.binaryLogistic, fit)
        XCTAssertEqual(reopened.workbook.sheets[0].columns[7].values, samples)

        let numericCSV = csv.replacingOccurrences(of: "Fit,", with: "0,").replacingOccurrences(of: "Hold,", with: "1,")
        let numeric = try DelimitedWorkbook.read(Data(numericCSV.utf8), name: "Numeric holdout")
        let numericCommand = command.replacingOccurrences(of: "\"Hold\"", with: "1")
        let numericResult = try SessionCommands.execute(numericCommand, workbook: numeric, sheetID: numeric.sheets[0].id)
        XCTAssertNil(numericResult.issue)
        XCTAssertEqual(numericResult.worksheet.columns.dropFirst(4).map(\.values), checked.worksheet.columns.dropFirst(4).map(\.values))

        let invalidCommand = command.replacingOccurrences(of: "\"Hold\"", with: "\"Other\"")
            .replacingOccurrences(of: "FITS C5;", with: "FITS C4;")
        let rejected = try SessionCommands.execute(invalidCommand, workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.worksheet.columns, sheet.columns)
    }

    func testGZLMStepwiseSelectsCategoricalTermAsOneGroup() throws {
        let rows = [("A", 2), ("B", 5), ("C", 8)].flatMap { group, events in
            [-1, 1].flatMap { noise in
                (0..<10).map { index in "\(index < events ? 1 : 0),\(group),\(noise),5" }
            }
        }
        let workbook = try DelimitedWorkbook.read(Data((["Outcome,Factor,Noise,Constant"] + rows).joined(separator: "\n").utf8), name: "Stepwise")
        let result = try SessionCommands.execute("""
            GZLM;
              RESPONSE C1;
              BINOMIAL;
              CATEGORICAL C2;
              CONTINUOUS C3 C4;
              STEPWISE;
              ENTER C3;
              FITS C5.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        let fit = try XCTUnwrap(result.reports.first?.binaryLogistic)
        XCTAssertEqual(fit.model.predictors.map(\.id), ["C2"])
        XCTAssertEqual(fit.tests.last?.df, 2)
        XCTAssertEqual(fit.observations.count, 60)
        let stored = try SigmaProject.decode(SigmaProject(workbook: result.workbook, runs: result.reports).encode())
        let model = try XCTUnwrap(stored.runs.first?.binaryLogistic?.model)
        for (level, expected) in [("A", 0.2), ("B", 0.5), ("C", 0.8)] {
            XCTAssertEqual(try model.predict([.text(level)]).probability, expected, accuracy: 1e-10)
        }
    }

    func testGZLMStepwisePreservesCompleteRowsAndInterceptOnlyPrediction() throws {
        let csv = "Outcome,X\n1,0\n0,0\n1,1\n0,1\n1,2\n0,2\n1,"
        let workbook = try DelimitedWorkbook.read(Data(csv.utf8), name: "Stepwise intercept")
        let result = try SessionCommands.execute("""
            GZLM;
              RESPONSE C1;
              CONTINUOUS C2;
              STEPWISE.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(result.issue)
        let fit = try XCTUnwrap(result.reports.first?.binaryLogistic)
        XCTAssertEqual(fit.missing, 1)
        XCTAssertEqual(fit.observations.count, 6)
        XCTAssertTrue(fit.model.predictors.isEmpty)
        XCTAssertEqual(try fit.model.predict([]).probability, 0.5, accuracy: 1e-12)
    }

    private func sample(_ name: String) throws -> Workbook {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_LOGISTIC_SAMPLES"] else {
            throw XCTSkip("MINITAB_LOGISTIC_SAMPLES is not set")
        }
        return try WorkbookReading.read(URL(fileURLWithPath: folder).appending(path: "\(name).MWX"))
    }
}
