import XCTest
@testable import SigmaCore

final class MultipleModelPredictionTests: XCTestCase {
    func testMMPredictUsesFirstAppearanceOrderAndCanSelectProjectModel() throws {
        let lines = (0..<24).map { index -> String in
            let a = index % 7, b = index / 3, c = (index * 2) % 5
            return "\(15 + 2 * a + 5 * b + c),\(22 + 7 * c - 3 * b + a),\(a),\(b),\(c)"
        }
        let workbook = try DelimitedWorkbook.read(Data((["Y,Z,A,B,C"] + lines).joined(separator: "\n").utf8), name: "Multiple predictions")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let a = sheet.columns[2], b = sheet.columns[3], c = sheet.columns[4]
        let first = try LinearRegression.fit(response: sheet.columns[0], predictors: [b, a])
        let second = try LinearRegression.fit(response: sheet.columns[1], predictors: [c, b])
        let models = [first, second].map {
            AnalysisRun(title: "Регрессия", worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                        inputs: [], metrics: [], regression: $0)
        }
        let run = try SessionCommands.execute("""
            MMPREDICT C1 C2;
              KPREDICTORS 3 2 4;
              TITLE "Two model predictions".
            MMPRED "multiple_regression|2";
              KPREDICTORS 4 3;
              CONFIDENCE 90;
              ITYPE 1.
            """, workbook: workbook, sheetID: sheet.id, availableModels: models)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.workbook, workbook)
        XCTAssertEqual(run.reports.count, 2)
        guard run.reports.count == 2 else { return }
        let tables = try XCTUnwrap(run.reports[0].minitabTables)
        XCTAssertEqual(tables[0].rows, [[.text("B"), .number(3)], [.text("A"), .number(2)], [.text("C"), .number(4)]])
        XCTAssertEqual(tables[1].title, "Two model predictions")
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[0][1].number), try first.model.predict([.number(3), .number(2)]).value, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(tables[1].rows[1][1].number), try second.model.predict([.number(4), .number(3)]).value, accuracy: 1e-10)
        let upper = try XCTUnwrap(run.reports[1].minitabTables?.last)
        XCTAssertEqual(upper.headers.count, 5)
        XCTAssertTrue(upper.headers.dropFirst(3).allSatisfy { $0.contains("90%") && $0.contains("верхняя") })
        let expected = try second.model.batchPredictionEvaluator(confidence: 0.9, interval: .upper, errorDF: second.errorDF)([.number(4), .number(3)], 1)
        XCTAssertEqual(try XCTUnwrap(upper.rows[0][3].number), try XCTUnwrap(expected.upper), accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(upper.rows[0][4].number), try XCTUnwrap(expected.predictionUpper), accuracy: 1e-10)

        for command in ["MMPREDICT C1 C2; KPREDICTORS 3 2.", "MMPREDICT C1 C1; KPREDICTORS 3 2.",
                        "MMPREDICT C1; KPREDICTORS 3 2; ITYPE 2.", "MMPREDICT C1; KPREDICTORS 3 2; TITLE \"\"."] {
            let rejected = try SessionCommands.execute(command.replacingOccurrences(of: "; ", with: ";\n  "),
                                                       workbook: workbook, sheetID: sheet.id, availableModels: models)
            XCTAssertNotNil(rejected.issue, command)
            XCTAssertTrue(rejected.reports.isEmpty, command)
            XCTAssertEqual(rejected.workbook, workbook, command)
        }
        var edited = workbook
        edited.sheets[0].dataRevision = UUID()
        let stale = try SessionCommands.execute("MMPREDICT C1;\n  KPREDICTORS 3 2.", workbook: edited, sheetID: sheet.id, availableModels: models)
        XCTAssertNotNil(stale.issue)
        XCTAssertTrue(stale.reports.isEmpty)
    }

    func testMMPredictRejectsMixedFamiliesAndUsesExistingGeneralizedPrediction() throws {
        let rows = (0..<30).map { index in
            "\(index % 3 == 0 ? 1 : 0),\(4 + index % 3 + index / 5),\(index % 5)"
        }
        let workbook = try DelimitedWorkbook.read(Data((["Event,Count,X"] + rows).joined(separator: "\n").utf8), name: "Different families")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let binary = try BinaryLogistic.fit(response: sheet.columns[0], event: .number(1), predictors: [sheet.columns[2]])
        let poisson = try PoissonRegression.fit(response: sheet.columns[1], predictors: [sheet.columns[2]])
        let reports = [
            AnalysisRun(title: "Двоичная модель", worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                        inputs: [], metrics: [], binaryLogistic: binary),
            AnalysisRun(title: "Модель Пуассона", worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                        inputs: [], metrics: [], poissonRegression: poisson),
        ]
        let rejected = try SessionCommands.execute("MMPREDICT C1 C2;\n  KPREDICTORS 2.", workbook: workbook, sheetID: sheet.id, availableModels: reports)
        XCTAssertTrue(rejected.issue?.contains("одного семейства") == true)
        XCTAssertTrue(rejected.reports.isEmpty)
        let checked = try SessionCommands.execute("MMPREDICT C2;\n  KPREDICTORS 2.", workbook: workbook, sheetID: sheet.id, availableModels: reports)
        XCTAssertNil(checked.issue)
        let table = try XCTUnwrap(checked.reports.first?.minitabTables?.last)
        XCTAssertEqual(table.headers.count, 5)
        XCTAssertEqual(try XCTUnwrap(table.rows[0][1].number), try poisson.model.predict([.number(2)]).count, accuracy: 1e-10)
        let selected = try SessionCommands.execute("MMPREDICT \"binary_logistic_regression|1\";\n  KPREDICTORS 2.", workbook: workbook,
                                                   sheetID: sheet.id, availableModels: reports)
        XCTAssertNil(selected.issue)
        let probabilities = try XCTUnwrap(selected.reports.first?.minitabTables?.last)
        XCTAssertEqual(probabilities.headers[1], "Вероятность события")
        XCTAssertEqual(try XCTUnwrap(probabilities.rows[0][1].number), try binary.model.predict([.number(2)]).probability, accuracy: 1e-10)
    }

    func testMMPredictMixedModelUsesSavedGroup() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_MIXED_SAMPLES"] else { throw XCTSkip("MINITAB_MIXED_SAMPLES is not set") }
        let workbook = try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent("Alfalfa.MWX"))
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let y = sheet.columns[0], variety = sheet.columns[1], field = sheet.columns[2]
        let fit = try MixedEffectsModel.fit(response: y, fixed: [variety], categorical: [variety.id], random: [.init(field)])
        let report = AnalysisRun(title: "Смешанная модель", worksheet: sheet.name, worksheetID: sheet.id, worksheetRevision: sheet.dataRevision,
                                 inputs: [], metrics: [], mixedEffects: fit)
        let result = try SessionCommands.execute("MMPREDICT C1;\n  KPREDICTORS 1 1.", workbook: workbook, sheetID: sheet.id, availableModels: [report])
        XCTAssertNil(result.issue)
        let row = try XCTUnwrap(result.reports.first?.minitabTables?.last?.rows.first)
        XCTAssertEqual(try XCTUnwrap(row[1].number), 3.8853391022, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(row[3].number), 3.666232721, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(row[6].number), 4.308891722, accuracy: 1e-7)
    }

    func testMMPredictInsulationMatchesPublishedIntervalsAndSurvivesMPX() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_STORED_FACTORIAL_SAMPLES"] else {
            throw XCTSkip("MINITAB_STORED_FACTORIAL_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("InsulationProperties_model.MWX")
        var project = try WorkbookReading.openProject(source)
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let standard = "MMPREDICT C12 C11 C10;\n  KPREDICTORS \"Formula2\" 98.4848 100 45;\n  KCOVARIATES 21.4875"
        let result = try SessionCommands.execute(standard + ".\n" + standard + ";\n  CONFIDENCE 90;\n  ITYPE -1.",
                                                 workbook: project.workbook, sheetID: sheet.id, availableModels: project.runs)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, project.workbook)
        XCTAssertEqual(result.reports.count, 2)
        guard result.reports.count == 2 else { return }
        let tables = try XCTUnwrap(result.reports[0].minitabTables)
        let expected = [[32.34, 1.04, 29.45, 35.22, 27.25, 37.43], [0.6826, 0.0597, 0.5167, 0.8484, 0.3899, 0.9753],
                        [25.608, 0.268, 24.863, 26.352, 24.294, 26.921]]
        for (index, row) in tables[1].rows.enumerated() {
            let scale = pow(10.0, [2.0, 4.0, 3.0][index])
            XCTAssertEqual(row.dropFirst().compactMap(\.number).map { ($0 * scale).rounded() }, expected[index].map { ($0 * scale).rounded() })
        }
        XCTAssertEqual(tables[1].rows.map { $0[0].text }, ["Strength", "Density", "Insulation"])
        XCTAssertEqual(tables[0].rows.last, [.text("MeasTemp"), .number(21.4875)])
        let lower = try XCTUnwrap(result.reports[1].minitabTables?.last)
        XCTAssertEqual(lower.headers.count, 5)
        XCTAssertTrue(lower.headers.dropFirst(3).allSatisfy { $0.contains("90%") && $0.contains("нижняя") })
        let implicit = try SessionCommands.execute("MMPREDICT C12 C11 C10;\n  KPREDICTORS \"Formula2\" 98.4848 100 45.",
                                                   workbook: project.workbook, sheetID: sheet.id, availableModels: project.runs)
        XCTAssertNil(implicit.issue)
        let implicitCovariate = try XCTUnwrap(implicit.reports.last?.minitabTables?.first?.rows.last?[1].number)
        XCTAssertEqual(implicitCovariate, 21.4875, accuracy: 1e-4)
        project.runs += result.reports
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: archive) }
        try MinitabProjectWriting.encode(project).write(to: archive)
        XCTAssertEqual(try WorkbookReading.openProject(archive).runs.suffix(2).map(\.minitabTables), result.reports.map(\.minitabTables))
    }
}
