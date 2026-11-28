import XCTest
@testable import SigmaCore

final class BinaryLogisticTests: XCTestCase {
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

    private func sample(_ name: String) throws -> Workbook {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_LOGISTIC_SAMPLES"] else {
            throw XCTSkip("MINITAB_LOGISTIC_SAMPLES is not set")
        }
        return try WorkbookReading.read(URL(fileURLWithPath: folder).appending(path: "\(name).MWX"))
    }
}
