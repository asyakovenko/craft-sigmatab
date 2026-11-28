import XCTest
@testable import SigmaCore

final class DiscriminantAnalysisTests: XCTestCase {
    func testEducationPlacementLinearClassificationAndCrossValidation() throws {
        let sheet = try educationPlacement()
        let fit = try DiscriminantAnalysis.fit(grouping: sheet.columns[0], predictors: Array(sheet.columns[1...2]),
                                               crossValidation: true)
        XCTAssertEqual(fit.groups, [.number(1), .number(2), .number(3)])
        XCTAssertEqual(fit.confusion(), [[59, 5, 0], [1, 53, 3], [0, 2, 57]])
        XCTAssertEqual(fit.confusion(validated: true), [[59, 5, 0], [1, 52, 3], [0, 3, 57]])
        XCTAssertEqual(fit.distances[0][1], 12.9853, accuracy: 0.00005)
        XCTAssertEqual(fit.distances[0][2], 48.0911, accuracy: 0.00005)
        XCTAssertEqual(fit.distances[1][2], 11.3197, accuracy: 0.00005)
        let coefficients = try XCTUnwrap(fit.coefficients)
        for (index, intercept) in [-9707.5, -9269.0, -8921.1].enumerated() {
            XCTAssertEqual(coefficients[index][0], intercept, accuracy: 0.05)
        }
        let fourth = fit.observations[3]
        XCTAssertEqual(fourth.actual, 0)
        XCTAssertEqual(fourth.fitted.group, 1)
        XCTAssertEqual(fourth.fitted.distances[0], 3.524, accuracy: 0.0005)
        XCTAssertEqual(fourth.fitted.probabilities[1], 0.562, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(fourth.validated).probabilities[1], 0.5778011191931308, accuracy: 1e-10)
    }

    func testQuadraticClassificationPriorsAndFreshPredictions() throws {
        let sheet = try educationPlacement()
        let fit = try DiscriminantAnalysis.fit(grouping: sheet.columns[0], predictors: Array(sheet.columns[1...2]),
                                               method: .quadratic, priorWeights: [2, 3, 5], crossValidation: true)
        XCTAssertNil(fit.coefficients)
        XCTAssertEqual(fit.priors, [0.2, 0.3, 0.5])
        XCTAssertEqual(fit.confusion(), [[58, 4, 0], [2, 54, 2], [0, 2, 58]])
        XCTAssertEqual(fit.confusion(validated: true), [[57, 4, 0], [3, 54, 2], [0, 2, 58]])
        let predicted = try fit.predict([.column([1114, nil]), .constant(50)])
        let first = try XCTUnwrap(predicted[0].score)
        XCTAssertEqual(first.group, 1)
        XCTAssertEqual(first.distances[1], 11.615013357441292, accuracy: 1e-10)
        XCTAssertEqual(first.probabilities[1], 0.755544391601502, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(fit.observations[3].validated).probabilities[1], 0.7940402418613667, accuracy: 1e-10)
        XCTAssertNil(predicted[1].score)
        XCTAssertThrowsError(try fit.predict([.column([1114]), .column([50, 51])]))
    }

    func testSessionStorageWithTextCodesAndMissingRowsIsAtomic() throws {
        let workbook = try DelimitedWorkbook.read(Data("Код,X\nБ,1\nА,8\nБ,2\nА,9\nБ,\nБ,3\nА,10\n".utf8), name: "Проверка")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let result = try SessionCommands.execute("""
            DISC 'Код',C2;
              PRIORS 1 2;
              XVAL;
              FITS C3-C4;
              LDF C5-C6;
              PREDICT 1.5;
              PREDICT C2;
              BRIEF 4.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let fit = try XCTUnwrap(report.discriminant)
        XCTAssertEqual(fit.groups, [.text("Б"), .text("А")])
        XCTAssertEqual(fit.observations.map(\.id), [1, 2, 3, 4, 6, 7])
        let fits = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C3" })
        let crossValidated = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C4" })
        let coefficients = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C5" })
        XCTAssertEqual(fits.kind, .text)
        XCTAssertEqual(fits.values[4], .missing)
        XCTAssertEqual(crossValidated.values[6], .text("А"))
        XCTAssertEqual(coefficients.sampleNumbers, fit.coefficientColumns()[0].sampleNumbers)
        XCTAssertEqual(fit.predictions[0].first?.score?.group, 0)
        XCTAssertNil(fit.predictions[1][4].score)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertFalse(project.isOutdated(report))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)

        let silent = try SessionCommands.execute("DISC C1,C2;\n FITS C3;\n BRIEF 0.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(silent.issue)
        XCTAssertTrue(silent.reports.isEmpty)
        XCTAssertEqual(silent.worksheet.columns.last?.kind, .text)
        for script in ["DISC C1 C2;\n LDF C3 C4;\n FITS C4.",
                       "DISC C1 C2;\n QUAD;\n LDF C3 C4.",
                       "DISC C1 C2;\n FITS C3 C4.",
                       "DISC C1 C2;\n PRIOR 1 0."] {
            let rejected = try SessionCommands.execute(script, workbook: workbook, sheetID: sheet.id)
            XCTAssertNotNil(rejected.issue, script)
            XCTAssertEqual(rejected.workbook, workbook)
        }
    }

    func testDegenerateInputsDateCodesAndCancellation() throws {
        let dates = Column(id: "C1", name: "Дата", kind: .dateSerial,
                           values: [45_000, 45_001, 45_000, 45_001].map(Cell.number), dateDisplay: .date)
        let predictor = Column(id: "C2", name: "X", kind: .numeric, values: [0, 3, 1, 4].map(Cell.number))
        let fit = try DiscriminantAnalysis.fit(grouping: dates, predictors: [predictor])
        XCTAssertEqual(fit.fitColumn().kind, .dateSerial)
        XCTAssertEqual(fit.fitColumn().dateDisplay, .date)
        let duplicate = Column(id: "C3", name: "Y", kind: .numeric, values: predictor.values)
        XCTAssertThrowsError(try DiscriminantAnalysis.fit(grouping: dates, predictors: [predictor, duplicate]))
        XCTAssertThrowsError(try DiscriminantAnalysis.fit(grouping: dates, predictors: [predictor], method: .quadratic, crossValidation: true))
        XCTAssertThrowsError(try DiscriminantAnalysis.fit(grouping: dates, predictors: [predictor], cancellation: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    private func educationPlacement() throws -> Worksheet {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_DISCRIMINANT_SAMPLES"] else {
            throw XCTSkip("MINITAB_DISCRIMINANT_SAMPLES is not set")
        }
        let input = URL(fileURLWithPath: root).appendingPathComponent("EducationPlacement.MWX")
        return try XCTUnwrap(WorkbookReading.read(input).sheets.first)
    }
}
