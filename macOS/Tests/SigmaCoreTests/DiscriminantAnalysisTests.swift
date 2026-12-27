import XCTest
@testable import SigmaCore

final class DiscriminantAnalysisTests: XCTestCase {
    func testMPXRetainsDiscriminantPredictionsAndCorrespondenceProfiles() throws {
        let workbook = try DelimitedWorkbook.read(Data("R,R2,C,C2,X\nB,2,X,u,1\nA,1,X,u,8\nA,2,Y,u,9\nB,2,Y,v,2\nA,1,X,v,10\nB,1,Y,v,3\n".utf8), name: "Study")
        let response = try SessionCommands.execute("""
            DISC C1 C5;
              PRIORS 1 2;
              XVAL;
              PREDICT 1.5;
              PREDICT C5;
              BRIEF 4.
            CA C1-C4;
              RCROSS;
              CCROSS;
              NCOMPONENTS 3;
              CTABLE;
              CHISQUARE;
              SPLOT;
              AXES 2 1, 3 2.
            MCA C1-C3;
              NCOMPONENTS 3;
              CSUPPLEMENTARY C4;
              SUPPLEMENTARY;
              CPLOT;
              AXES 2 1, 3 2;
              ITABLE;
              BURT.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(response.issue)
        XCTAssertEqual(response.reports.count, 3)
        var project = SigmaProject(workbook: response.workbook, runs: response.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            let warning = MinitabProjectWriting.graphSummaryWarning(for: project) ?? ""
            XCTAssertTrue(warning.contains("CA, MCA"))
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.count, 3)
            guard project.runs.count == 3 else { return }
            for (saved, original) in zip(project.runs, response.reports) {
                XCTAssertEqual(saved.inputs, original.inputs)
                XCTAssertEqual(saved.parameters, original.parameters)
                XCTAssertEqual(saved.discriminant, original.discriminant)
                XCTAssertEqual(saved.correspondence, original.correspondence)
                XCTAssertEqual(saved.multipleCorrespondence, original.multipleCorrespondence)
                XCTAssertNil(saved.minitabTables)
                XCTAssertEqual(project.isOutdated(saved), stale)
                let text = try ResultOutputExport.plainText(saved)
                if let fit = saved.discriminant {
                    XCTAssertTrue(text.contains("Перекрёстная проверка") && text.contains("Прогноз · набор 2"))
                    XCTAssertEqual(try fit.predict([.constant(1.5)]), fit.predictions.first)
                } else if saved.correspondence != nil {
                    XCTAssertTrue(text.contains("Вклады в χ²") && text.contains("Профили строк"))
                } else {
                    XCTAssertTrue(text.contains("Индикаторы") && text.contains("Дополнительные категории"))
                    XCTAssertTrue(text.contains("Таблица Бёрта"))
                }
            }
        }
    }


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

    func testShiftedGroupsPreserveCrossValidationAndSavedPredictions() throws {
        func fit(_ origin: Double, _ method: DiscriminantAnalysis.Method) throws -> DiscriminantAnalysis.Result {
            let group = Column(id: "C1", name: "Group", kind: .numeric,
                               values: (0..<12).map { .number(Double($0 / 6)) })
            let x = Column(id: "C2", name: "X", kind: .numeric, values: (0..<12).map { i in
                let value = (i * i + 3 * i + 25) % 17 + i / 6 * 3
                return .number(origin + Double(value * 2))
            })
            let y = Column(id: "C3", name: "Y", kind: .numeric, values: (0..<12).map { i in
                let value = (i * i * 3 + i * 5 + 15) % 23 + i / 6 * 2
                return .number(-origin + Double(value * 2))
            })
            return try DiscriminantAnalysis.fit(grouping: group, predictors: [x, y], method: method,
                                                priorWeights: [3, 4], crossValidation: true)
        }
        let origin = 1e16
        for method in DiscriminantAnalysis.Method.allCases {
            let base = try fit(0, method)
            let data = try JSONEncoder().encode(fit(origin, method))
            let restored = try JSONDecoder().decode(DiscriminantAnalysis.Result.self, from: data)
            try restored.validate()
            XCTAssertEqual(restored.confusion(), base.confusion())
            XCTAssertEqual(restored.confusion(validated: true), base.confusion(validated: true))
            for (saved, expected) in zip(restored.observations, base.observations) {
                XCTAssertEqual(saved.fitted.probabilities[0], expected.fitted.probabilities[0], accuracy: 1e-11)
                XCTAssertEqual(try XCTUnwrap(saved.validated).probabilities[0],
                               try XCTUnwrap(expected.validated).probabilities[0], accuracy: 1e-11)
            }
            let expected = try XCTUnwrap(base.predict([.constant(16), .constant(24)])[0].score)
            let actual = try XCTUnwrap(restored.predict([.constant(origin + 16), .constant(-origin + 24)])[0].score)
            XCTAssertEqual(actual.probabilities[0], expected.probabilities[0], accuracy: 1e-11)
        }
    }

    func testQuadraticReportPreservesConfusionDirectionAndMissingPredictions() throws {
        let sheet = try educationPlacement()
        var fit = try DiscriminantAnalysis.fit(grouping: sheet.columns[0], predictors: Array(sheet.columns[1...2]),
                                              method: .quadratic, priorWeights: [2, 3, 5], crossValidation: true)
        try fit.addPredictions([.column([1114, nil]), .constant(50)])
        let tables = fit.exportTables
        let cv = try XCTUnwrap(tables.first { $0.title == "Перекрёстная проверка" })
        XCTAssertEqual(Array(cv.rows[0].dropFirst()), [.number(57), .number(4), .number(0)])
        XCTAssertEqual(Array(cv.rows[3].dropFirst()), Array(repeating: .number(60), count: 3))
        XCTAssertNil(tables.first { $0.title == "Линейная дискриминантная функция" })
        let prediction = try XCTUnwrap(tables.first { $0.title == "Прогноз · набор 1" })
        XCTAssertEqual(prediction.rows[0][1], .text(fit.groupLabels[1]))
        XCTAssertEqual(prediction.rows[0][6], .number(try XCTUnwrap(fit.predictions[0][0].score).probabilities[1]))
        XCTAssertEqual(prediction.rows[1], [.number(2)] + Array(repeating: .missing, count: 7))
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
