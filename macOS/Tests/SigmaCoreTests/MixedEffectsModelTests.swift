import XCTest
@testable import SigmaCore

final class MixedEffectsModelTests: XCTestCase {
    func testPredictionUnusualnessUsesStrictAndCappedCutoffs() {
        let classify = MixedEffectsModel.PredictionUnusualness.classify
        XCTAssertNil(classify(0.75, 6, 24))
        XCTAssertEqual(classify(0.75.nextUp, 6, 24), .unusual)
        XCTAssertEqual(classify(1.25, 6, 24), .unusual)
        XCTAssertEqual(classify(1.25.nextUp, 6, 24), .extremelyUnusual)
        XCTAssertNil(classify(0.99, 12, 24))
        XCTAssertEqual(classify(0.99.nextUp, 12, 24), .unusual)
        let cappedExtreme = 0.99 * (5.0 / 3.0)
        XCTAssertEqual(classify(cappedExtreme, 12, 24), .unusual)
        XCTAssertEqual(classify(cappedExtreme.nextUp, 12, 24), .extremelyUnusual)
    }

    func testMPXRetainsMixedForecastsAndNewGroupDiagnostics() throws {
        let book = try sample("Alfalfa.MWX")
        let sheet = book.sheets[0]
        let columns = sheet.columns
        let fit = try MixedEffectsModel.fit(response: columns[0], fixed: [columns[1]], categorical: [columns[1].id],
                                            random: [.init(columns[2])])
        let model = try XCTUnwrap(fit.predictionModel)
        let report = try model.predict([
            .init(values: [columns[1].id: .number(1), columns[2].id: .number(1)], sourceRow: 4),
            .init(values: [columns[1].id: .number(1), columns[2].id: .number(9)], sourceRow: 6)
        ], confidence: 0.95)
        let plain = AnalysisRun(title: "Прогноз", worksheet: sheet.name, worksheetID: sheet.id,
                                worksheetRevision: sheet.dataRevision, inputs: report.rows[0].settings,
                                metrics: [], mixedPrediction: report)
        let detailed = report.report(in: sheet, model: model, modelTable: true, commands: [])
        var project = SigmaProject(workbook: book, runs: [plain, detailed])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.compactMap(\.mixedPrediction), [report, report])
            XCTAssertEqual(project.runs.map(\.inputs), [plain.inputs, detailed.inputs])
            XCTAssertEqual(project.runs.map { project.isOutdated($0) }, [stale, stale])
            let first = try XCTUnwrap(project.runs.first)
            XCTAssertNil(first.minitabTables)
            XCTAssertEqual(project.runs.last?.minitabTables?.compactMap(\.title), ["Модель"])
            let withModel = try ResultOutputExport.plainText(XCTUnwrap(project.runs.last))
            XCTAssertTrue(withModel.contains("Предикторы"))
            let text = try ResultOutputExport.plainText(first)
            XCTAssertTrue(text.contains("Новые группы"))
            XCTAssertTrue(text.contains("Field"))
            XCTAssertTrue(text.contains("Маргинальный прогноз"))
        }
    }

    func testPublishedAlfalfaAndRoundTrip() throws {
        let workbook = try sample("Alfalfa.MWX")
        let columns = try XCTUnwrap(workbook.sheets.first).columns
        let result = try MixedEffectsModel.fit(response: columns[0], fixed: [columns[1]], categorical: [columns[1].id],
                                               random: [.init(columns[2])])
        XCTAssertEqual(result.observations.count, 24)
        XCTAssertEqual(result.missing, 0)
        XCTAssertEqual(result.variances[0].variance, 0.077918888889, accuracy: 1e-7)
        XCTAssertEqual(result.variances[1].variance, 0.028924166667, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(result.variances[0].standardError), 0.067579515975, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(result.variances[1].p), 0.00308494966, accuracy: 1e-7)
        XCTAssertEqual(result.deviance, 7.7360119999, accuracy: 1e-7)
        XCTAssertEqual(result.rSquared, 0.92333301562, accuracy: 1e-7)
        XCTAssertEqual(result.adjustedRSquared, 0.90203663107, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(result.aicc), 12.536012, accuracy: 1e-6)
        XCTAssertEqual(result.bic, 13.5167555, accuracy: 1e-6)
        let variety = try XCTUnwrap(result.fixedTests.first)
        XCTAssertEqual(variety.numeratorDF, 5)
        XCTAssertEqual(try XCTUnwrap(variety.denominatorDF), 15, accuracy: 1e-5)
        XCTAssertEqual(variety.f, 26.288196145, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(result.coefficients[0].df), 3, accuracy: 1e-5)
        XCTAssertEqual(result.coefficients[1].value, 0.3854166667, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(result.coefficients[1].df), 15, accuracy: 1e-5)
        XCTAssertEqual(result.observations[0].marginalFit, 3.48, accuracy: 1e-8)
        XCTAssertEqual(result.observations[0].conditionalFit, 3.8853391022, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(result.observations[0].marginalStandardized), 2.1902208449, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(result.observations[4].conditionalStandardized), 2.4007328115, accuracy: 1e-6)
        let field = try XCTUnwrap(result.randomEffects?.first)
        XCTAssertEqual(field.estimate, 0.405339102214, accuracy: 1e-7)
        XCTAssertEqual(field.standardError, 0.151276535855, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(field.df), 3.591812516299, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(field.p), 0.061932401158, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(field.lower), -0.034182925363, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(field.upper), 0.844861129792, accuracy: 1e-7)
        let project = SigmaProject(workbook: workbook, runs: [AnalysisRun(title: "Mixed", worksheet: "Sample",
                                  inputs: [], metrics: [], mixedEffects: result)])
        let restored = try SigmaProject.decode(project.encode())
        XCTAssertEqual(restored, project)
        let model = try XCTUnwrap(restored.runs.first?.mixedEffects?.predictionModel)
        let recalculated = try XCTUnwrap(model.randomEffectEstimates().first)
        XCTAssertEqual(recalculated.standardError, field.standardError, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(recalculated.p), try XCTUnwrap(field.p), accuracy: 1e-12)
        let report = try model.predict([
            .init(values: [columns[1].id: .number(1), columns[2].id: .number(1)], sourceRow: 4),
            .init(values: [columns[1].id: .number(1), columns[2].id: .number(9)], sourceRow: 6)
        ], confidence: 0.95)
        XCTAssertEqual(report.rows.map(\.sourceRow), [4, 6])
        let selected = try XCTUnwrap(report.rows.first?.conditional)
        XCTAssertNil(selected.unusualness)
        XCTAssertEqual(selected.value, 3.8853391022, accuracy: 1e-7)
        XCTAssertEqual(selected.standardError, 0.1031305471, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(selected.confidenceDF), 15.58049805, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(selected.predictionDF), 15.15885937, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(selected.confidenceInterval).lower, 3.666232721, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(selected.predictionInterval).upper, 4.308891722, accuracy: 1e-7)
        let marginal = try XCTUnwrap(report.rows.first?.marginal)
        XCTAssertEqual(marginal.unusualness, .unusual)
        XCTAssertEqual(marginal.value, 3.48, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(marginal.confidenceDF), 4.919010012, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(marginal.confidenceInterval).upper, 3.902210268, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(marginal.predictionInterval).lower, 2.535909141, accuracy: 1e-7)
        XCTAssertNil(report.rows.last?.conditional)
        XCTAssertEqual(report.rows.last?.marginal, marginal)
        XCTAssertEqual(report.rows.last?.newGroups, ["Field"])
        XCTAssertThrowsError(try model.predict([.init(values: [columns[1].id: .number(9)])], confidence: 0.95))
    }

    func testFactorialPlotsUseConditionalMeansAndReopenFromMPX() throws {
        let workbook = try sample("Alfalfa.MWX")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let command = """
            REML;
              RESPONSE C1;
              CATEGORICAL C2 C3;
              RANDOM C3;
              TERMS C2 C3.
            FACPLOT C1;
              FACTORS C2 C3;
              GMAIN;
              GINT;
              FULL;
              GALL.
            """
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        let report = try XCTUnwrap(result.reports.last)
        let panels = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(panels.map(\.title), ["Variety", "Field", "Variety × Field", "Field × Variety"])
        XCTAssertTrue(panels.allSatisfy(FactorialEffectsPlot.isPlotTable))
        XCTAssertEqual(try XCTUnwrap(panels[0].rows.first?[2].number), 3.48, accuracy: 1e-8)
        let y = sheet.columns[0].values.compactMap(\.number)
        let grandMean = y.reduce(0, +) / Double(y.count)
        XCTAssertEqual(try XCTUnwrap(panels[1].rows.first?[2].number), grandMean + 0.405339102214, accuracy: 1e-7)
        XCTAssertEqual(panels[1].section, "FACPLOT · Условные средние")
        XCTAssertEqual(panels[2].section, "FACPLOT · Средние по данным")
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.last?.minitabTables, panels)
        let commandAfterReading = """
            FACPLOT "mixed_effects_model|1";
              FACTORS C2 C3;
              GMAIN;
              GMODEL.
            """
        let replay = try SessionCommands.execute(commandAfterReading, workbook: reopened.workbook, sheetID: reopened.workbook.sheets[0].id,
                                                 availableModels: reopened.runs)
        XCTAssertNil(replay.issue)
        XCTAssertEqual(replay.reports.first?.minitabTables, Array(panels.prefix(2)))
    }

    func testCrossedFactorsWithCovariateREMLAndML() throws {
        let workbook = try sample("CrossedIntercepts.csv")
        let columns = try XCTUnwrap(workbook.sheets.first).columns
        for (method, expected, slope) in [(MixedEffectsModel.Estimation.reml, [3.377910929, 1.952264678, 0.443076063], 2.082782069),
                                          (.ml, [2.739028821, 1.835355283, 0.435218355], 2.082830442)] {
            let result = try MixedEffectsModel.fit(response: columns[0], fixed: [columns[1]],
                                                   random: [.init(columns[2]), .init(columns[3])], estimation: method)
            XCTAssertEqual(result.observations.count, 65)
            XCTAssertEqual(result.missing, 7)
            for (row, target) in zip(result.variances, expected) { XCTAssertEqual(row.variance, target, accuracy: 1e-6) }
            XCTAssertEqual(result.coefficients[1].value, slope, accuracy: 1e-8)
            XCTAssertNotNil(result.fixedTests[0].denominatorDF)
            if method == .ml {
                let model = try XCTUnwrap(result.predictionModel)
                let scenarios: [MixedEffectsModel.PredictionScenario] = [
                    .init(values: [columns[1].id: .number(2), columns[2].id: .number(0), columns[3].id: .number(0)], sourceRow: 2),
                    .init(values: [columns[2].id: .number(0)], sourceRow: 3)
                ]
                let report = try model.predict(scenarios, confidence: 0.95)
                let both = try XCTUnwrap(report.rows.first?.conditional)
                XCTAssertEqual(both.value, 13.8290486168, accuracy: 1e-7)
                XCTAssertEqual(try XCTUnwrap(both.predictionDF), 56.22687611, accuracy: 1e-4)
                let partial = try XCTUnwrap(report.rows.last?.conditional)
                XCTAssertEqual(partial.value, 8.5488648621, accuracy: 1e-7)
                XCTAssertEqual(try XCTUnwrap(partial.predictionInterval).upper, 12.2885168482, accuracy: 1e-6)
                XCTAssertEqual(report.rows.last?.newGroups, ["Operator"])
                let extrapolation = try model.predict([
                    .init(values: [columns[1].id: .number(60), columns[2].id: .number(0), columns[3].id: .number(0)])
                ], confidence: 0.95)
                let distant = try XCTUnwrap(extrapolation.rows.first)
                XCTAssertEqual(distant.extrapolated, [columns[1].name])
                XCTAssertEqual(distant.conditional?.unusualness, .extremelyUnusual)
                XCTAssertEqual(distant.marginal.unusualness, .extremelyUnusual)
                let exported = report.worksheetColumns()
                XCTAssertEqual(exported.first?.values, [.number(2), .number(3)])
                XCTAssertEqual(exported.map(\.values.count), Array(repeating: 2, count: exported.count))
                let stored = AnalysisRun(title: "Forecast", worksheet: "Crossed", inputs: [], metrics: [], mixedPrediction: extrapolation)
                let project = SigmaProject(workbook: Workbook(name: "Crossed", sheets: []), runs: [stored])
                XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
            }
        }
    }

    func testSessionMixedModelStorageAndPredictions() throws {
        var workbook = try sample("Alfalfa.MWX")
        var sheet = try XCTUnwrap(workbook.sheets.first)
        let weights = (0..<sheet.rowCount).map { row -> Cell in
            if row == 4 { return .number(0) }
            if row == 7 { return .missing }
            return .number(Double(1 + row % 3))
        }
        try sheet.storeNumericColumns([Column(id: "C4", name: "Weight", kind: .numeric, values: weights)])
        try workbook.replaceSheet(sheet)
        let command = """
            REML;
              RESPONSE C1;
              CATEGORICAL C2 C3;
              RANDOM C3;
              TERMS C2 C3;
              WEIGHT C4;
              SATTERTHWAITE;
              CFITS C5;
              VARCOMP C6;
              BLUP C7;
              XMATRIX M1;
              ZMATRIX M2;
              FIXCOV M3;
              TCONDITIONAL 1.
            PREDICT C1;
              KPREDICTORS 1 1;
              KPREDICTORS 1 9;
              ITYPE -1;
              PFITS C8;
              CPFITS C9;
              CCLIMITS C10 C11.
            PREDICT C1;
              CPREDICTORS C2 C3;
              NODEFAULT;
              CPFITS C12.
            """
        let outcome = try SessionCommands.execute(command, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.history.count, 3)
        XCTAssertEqual(outcome.reports.count, 2)
        let fit = try XCTUnwrap(outcome.reports.first?.mixedEffects)
        XCTAssertEqual(fit.observations.count, 22)
        XCTAssertEqual(fit.missing, 1)
        XCTAssertEqual(fit.excludedZeroWeights, 1)
        XCTAssertEqual(fit.variances[0].variance, 0.04266329313, accuracy: 1e-7)
        XCTAssertEqual(fit.variances[1].variance, 0.03775386141, accuracy: 1e-7)
        let output = outcome.worksheet
        XCTAssertEqual(try XCTUnwrap(output.columns[4].values[0].number), 3.77444955602, accuracy: 1e-7)
        XCTAssertEqual(output.columns[4].values[4], .missing)
        XCTAssertEqual(output.columns[4].values[7], .missing)
        XCTAssertEqual(output.columns[5].values[0].number, fit.variances[0].variance)
        XCTAssertEqual(try XCTUnwrap(output.columns[6].values[0].number), 0.29444955602, accuracy: 1e-7)
        XCTAssertEqual(try output.matrixColumns(1).count, 6)
        XCTAssertEqual(try output.matrixColumns(2).count, 4)
        XCTAssertEqual(outcome.reports[0].minitabTables?.last?.rows.count, 22)
        let prediction = try XCTUnwrap(outcome.reports.last?.mixedPrediction)
        XCTAssertEqual(prediction.interval, .lower)
        XCTAssertEqual(try XCTUnwrap(output.columns[7].values[0].number), 3.48, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(output.columns[8].values[0].number), 3.77444955602, accuracy: 1e-7)
        XCTAssertEqual(output.columns[8].values[1], .missing)
        XCTAssertNotNil(output.columns[9].values[0].number)
        XCTAssertEqual(output.columns[10].values[0], .missing)
        XCTAssertEqual(output.columns[11].values[0], output.columns[8].values[0])
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)

        let adjusted = try SessionCommands.execute(command.replacingOccurrences(of: "SATTERTHWAITE;", with: "KENWARDROGER;"),
                                                  workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(adjusted.issue)
        let kr = try XCTUnwrap(adjusted.reports.first?.mixedEffects)
        XCTAssertEqual(kr.fixedEffectMethod, .kenwardRoger)
        XCTAssertEqual(kr.variances, fit.variances)
        XCTAssertEqual(kr.coefficients[1].standardError, 0.085746772486, accuracy: 1e-7)
        let adjustedFixed = try adjusted.worksheet.matrixColumns(3)
        XCTAssertEqual(try XCTUnwrap(adjustedFixed[1].values[1].number), pow(kr.coefficients[1].standardError, 2), accuracy: 1e-12)
        XCTAssertGreaterThan(kr.coefficients[1].standardError, fit.coefficients[1].standardError)
        let variety = try XCTUnwrap(kr.fixedTests.first)
        XCTAssertEqual(try XCTUnwrap(variety.denominatorDF), 13.007396116, accuracy: 1e-6)
        XCTAssertEqual(variety.f, 39.440996205, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(variety.p), 2.063728081e-7, accuracy: 1e-12)
        let krPrediction = try XCTUnwrap(adjusted.reports.last?.mixedPrediction?.rows.first)
        XCTAssertEqual(krPrediction.marginal.standardError, 0.141789593711, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(krPrediction.marginal.confidenceDF), 8.007157130, accuracy: 1e-6)
        XCTAssertEqual(krPrediction.conditional, prediction.rows.first?.conditional)
        let krProject = SigmaProject(workbook: adjusted.workbook, runs: adjusted.reports)
        let restored = try SigmaProject.decode(krProject.encode())
        XCTAssertEqual(restored, krProject)
        let defaultMethod = try SessionCommands.execute(command.replacingOccurrences(of: "SATTERTHWAITE;", with: ""),
                                                       workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(defaultMethod.issue)
        XCTAssertEqual(defaultMethod.reports.first?.mixedEffects, kr)
    }

    func testRandomSlopesAndCrossedFactorsThroughSession() throws {
        let intercepts = [-2.0, -1.5, 0.2, 0.9, 2.6, 0.5]
        let slopes = [-1.1, 0.7, 0.5, -0.5, -0.8, 1.3]
        let shifts = [[0.80, -0.30], [-0.60, 0.40], [0.18, -0.86], [-0.44, 0.95], [0.72, -0.55], [-0.92, 0.49]]
        var y: [Cell] = [], x: [Cell] = [], site: [Cell] = [], treatments: [Cell] = []
        for group in intercepts.indices {
            for treatment in 0...1 {
                for (index, factor) in (-2...2).enumerated() {
                    let error = Double(((group + 1) * (index + 3) * (treatment + 2)) % 13 - 6) * 0.067
                    let fixed = 10 + 1.9 * Double(factor) + 1.3 * Double(treatment)
                    let random = intercepts[group] + slopes[group] * Double(factor) + shifts[group][treatment]
                    y.append(.number(fixed + random + error))
                    x.append(.number(Double(factor)))
                    site.append(.number(Double(group + 1)))
                    treatments.append(.number(Double(treatment)))
                }
            }
        }
        let sheet = Worksheet(id: 0, name: "Random terms", rowCount: y.count, columns: [
            Column(id: "C1", name: "Response", kind: .numeric, values: y),
            Column(id: "C2", name: "X", kind: .numeric, values: x),
            Column(id: "C3", name: "Site", kind: .numeric, values: site),
            Column(id: "C4", name: "Treatment", kind: .numeric, values: treatments)
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let script = """
            REML;
              RESPONSE C1;
              CONTINUOUS C2;
              CATEGORICAL C3 C4;
              RANDOM C3;
              TERMS C2 C4 C3 C3*C2 C3*C4;
              SATTERTHWAITE;
              ITYPE 1;
              VARCOMP C5;
              BLUP C6;
              TRANDOM;
              TCOVARIANCE;
              MEANS C4 C3 C3*C4 C2;
              TMEANS;
              SMEANS C9;
              COVARIANCE M2;
              FIXCOV M3;
              ZMATRIX M1.
            PREDICT C1;
              KPREDICTORS 1 1;
              KCOVARIATES 2.5;
              KPREDICTORS 1 99;
              KCOVARIATES 2.5;
              PFITS C7;
              CPFITS C8.
            """
        let run = try SessionCommands.execute(script, workbook: workbook, sheetID: 0)
        XCTAssertNil(run.issue)
        let fit = try XCTUnwrap(run.reports.first?.mixedEffects)
        XCTAssertEqual(fit.variances.map(\.name), ["Site", "Site × X", "Site × Treatment", "Ошибка"])
        for (value, expected) in zip(fit.variances, [2.380574933333, 0.928329073690, 0.858698871429, 0.066832659524]) {
            XCTAssertEqual(value.variance, expected, accuracy: 1e-6)
        }
        XCTAssertEqual(fit.observations[0].conditionalFit, 7.381323517962, accuracy: 1e-7)
        let output = run.worksheet
        let matrix = try output.matrixColumns(1)
        XCTAssertEqual(matrix.count, 24)
        XCTAssertEqual(Array(matrix[6].values.prefix(5)), (-2...2).map { Cell.number(Double($0)) })
        XCTAssertEqual(try XCTUnwrap(output.columns[5].values[6].number), -1.139365382926, accuracy: 1e-7)
        let random = try XCTUnwrap(fit.randomEffects)
        XCTAssertEqual(random.count, 24)
        XCTAssertEqual(random[6].standardError, 0.396857932436, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(random[6].df), 5.143059717324, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(random[6].p), 0.033833616833, accuracy: 1e-7)
        XCTAssertNil(random[6].lower)
        XCTAssertEqual(try XCTUnwrap(random[6].upper), -0.344565042548, accuracy: 1e-7)
        let varianceCovariance = try output.matrixColumns(2)
        XCTAssertEqual(try XCTUnwrap(varianceCovariance[1].values[1].number), 0.347204654003, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(varianceCovariance[0].values[2].number), -0.152099613538, accuracy: 1e-7)
        let fixedCovariance = try output.matrixColumns(3)
        XCTAssertEqual(try XCTUnwrap(fixedCovariance[1].values[1].number), 0.155278451111, accuracy: 1e-7)
        let tables = try XCTUnwrap(run.reports.first?.minitabTables)
        let randomTable = try XCTUnwrap(tables.first { $0.title == "Оценки случайных эффектов" })
        XCTAssertEqual(randomTable.rows[6][3].number, random[6].standardError)
        XCTAssertEqual(randomTable.rows[6][7], .missing)
        XCTAssertEqual(tables.first { $0.title == "Ковариации компонентов дисперсии" }?.rows.count, 4)
        let means = try XCTUnwrap(fit.fittedMeans)
        XCTAssertEqual(means.count, 21)
        XCTAssertEqual(means[0].kind, .marginal)
        XCTAssertEqual(means[0].value, 10.129166666667, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(means[0].standardError), 0.736278970756, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(means[0].df), 6.511845495726, accuracy: 1e-5)
        XCTAssertEqual(means[2].kind, .conditional)
        XCTAssertEqual(means[2].value, 9.270421410849, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(means[2].upper), 10.446239282194, accuracy: 1e-7)
        XCTAssertNil(means[2].lower)
        XCTAssertEqual(means[8].value, 8.889026085443, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(means[8].standardError), 0.115186597944, accuracy: 1e-7)
        XCTAssertEqual(means[20].kind, .covariate)
        XCTAssertEqual(means[20].value, 0, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(means[20].standardDeviation), 1.426148065625, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(output.columns.first { $0.id == "C9" }).values[2].number, means[2].value)
        XCTAssertEqual(tables.first { $0.title == "Скорректированные средние" }?.rows.count, 20)
        let rows = try XCTUnwrap(run.reports.last?.mixedPrediction?.rows)
        let conditional = try XCTUnwrap(rows[0].conditional)
        XCTAssertEqual(conditional.value, 10.978487308902, accuracy: 1e-7)
        XCTAssertEqual(conditional.standardError, 0.184636762661, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(conditional.predictionInterval?.upper), 11.619540063271, accuracy: 1e-7)
        XCTAssertNil(rows[1].conditional)
        XCTAssertEqual(rows[1].marginal.value, 16.238375, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(rows[1].marginal.predictionInterval?.upper), 23.513885416610, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(output.columns.first { $0.id == "C8" }).values[1], .missing)
        let project = SigmaProject(workbook: run.workbook, runs: run.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testSessionComparisonsUseStoredMixedModelAndAdjustFamilies() throws {
        let sample = try sample("Alfalfa.MWX")
        let id = try XCTUnwrap(sample.sheets.first?.id)
        let outcome = try SessionCommands.execute("""
            REML;
              RESPONSE C1;
              CATEGORICAL C2 C3;
              RANDOM C3;
              TERMS C2 C3;
              SATTERTHWAITE.
            COMPARE C1;
              PAIRWISE C2;
              TUKEY;
              FISHER;
              BONFERRONI;
              SIDAK;
              TGROUPING;
              TMTEST.
            COMPARE C1;
              PAIRWISE C3;
              FISHER;
              TMTEST.
            COMPARE C1;
              MCONTROL C2;
              LEVELS C2 1;
              DUNNETT;
              ALTERNATIVE 1;
              GINTPLOT;
              TMTEST.
            """, workbook: sample, sheetID: id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.count, 4)
        let comparisons = try XCTUnwrap(outcome.reports[1].mixedComparisons)
        XCTAssertFalse(comparisons.showIntervals)
        XCTAssertEqual(comparisons.families.map(\.method), [.tukey, .fisher, .bonferroni, .sidak])
        XCTAssertEqual(comparisons.families.map { $0.pairs.count }, [15, 15, 15, 15])
        let pair = try XCTUnwrap(comparisons.families.first?.pairs.first)
        XCTAssertEqual(pair.difference, -0.24, accuracy: 1e-9)
        XCTAssertEqual(pair.standardError, 0.12025840234, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(pair.df), 15, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(pair.p), 0.38846098130, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(pair.lower), -0.63071571996, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(comparisons.families[2].pairs[0].p), 0.96683605968, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(comparisons.families[3].pairs[0].p), 0.63190061110, accuracy: 1e-6)
        XCTAssertNotNil(comparisons.families[0].groups.first?.letters.first)
        let random = try XCTUnwrap(outcome.reports[2].mixedComparisons?.families.first)
        XCTAssertEqual(random.pairs.count, 6)
        XCTAssertEqual(random.pairs[0].difference, -0.52266377942, accuracy: 1e-7)
        XCTAssertNotNil(random.pairs[0].df)
        let controlled = try XCTUnwrap(outcome.reports[3].mixedComparisons?.families.first)
        XCTAssertEqual(controlled.method, .dunnett)
        XCTAssertEqual(controlled.alternative, .greater)
        XCTAssertEqual(controlled.groups.filter(\.control).map(\.level), ["1"])
        XCTAssertEqual(controlled.pairs.count, 5)
        XCTAssertNotNil(controlled.pairs[0].lower)
        XCTAssertNil(controlled.pairs[0].upper)
        XCTAssertEqual(outcome.reports[3].minitabTables?.count, 1)
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        let restored = try SigmaProject.decode(project.encode())
        XCTAssertEqual(restored, project)
        let replay = try SessionCommands.execute("COMPARE C1;\nPAIRWISE C2;\nTUKEY.", workbook: restored.workbook,
                                                sheetID: id, availableModels: restored.runs)
        XCTAssertNil(replay.issue)
        XCTAssertEqual(replay.reports.first?.mixedComparisons?.families.first, comparisons.families.first)
    }

    func testNestedGroupingUsesTheParentAndBoundaryCanBeZero() throws {
        let rows = Array(0..<18)
        func column(_ name: String, _ numbers: [Double]) -> Column {
            Column(id: name, name: name, kind: .numeric, values: numbers.map(Cell.number))
        }
        let site = column("Site", rows.map { Double($0 / 6) })
        let reused = column("Lot", rows.map { Double(($0 / 3) % 2) })
        let unique = column("Unique Lot", rows.map { Double($0 / 3) })
        let y = column("Y", rows.map { Double(5 + 3 * ($0 / 6) + 2 * (($0 / 3) % 2)) + 0.4 * Double($0 % 3 - 1) })
        let nested = try MixedEffectsModel.fit(response: y, fixed: [], random: [.init(site), .init(reused, within: [site])],
                                               meanTerms: [RegressionTerm([reused.id])])
        let relabeled = try MixedEffectsModel.fit(response: y, fixed: [], random: [.init(site), .init(unique)])
        XCTAssertEqual(nested.variances.map(\.variance), relabeled.variances.map(\.variance))
        let nestedMeans = try XCTUnwrap(nested.fittedMeans)
        XCTAssertEqual(nestedMeans.count, 6)
        XCTAssertEqual(nestedMeans[0].level, "0 (Site = 0)")
        XCTAssertThrowsError(try MixedEffectsModel.fit(response: y, fixed: [], random: [.init(site, within: [reused]), .init(reused, within: [site])]))
        let equalGroups = column("Equal", rows.map { Double($0 % 3) })
        let boundary = try MixedEffectsModel.fit(response: equalGroups, fixed: [], random: [.init(site)])
        XCTAssertEqual(boundary.variances[0].variance, 0, accuracy: 1e-9)
        XCTAssertNil(boundary.variances[0].p)
        XCTAssertTrue(try XCTUnwrap(boundary.randomEffects).allSatisfy { $0.estimate == 0 && $0.standardError == 0 && $0.df == nil })
    }

    private func sample(_ name: String) throws -> Workbook {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_MIXED_SAMPLES"] else {
            throw XCTSkip("MINITAB_MIXED_SAMPLES is not set")
        }
        return try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent(name))
    }
}
