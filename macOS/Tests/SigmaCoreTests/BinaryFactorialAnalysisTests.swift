import XCTest
@testable import SigmaCore

final class BinaryFactorialAnalysisTests: XCTestCase {
    func testMPXRetainsBinaryFactorialReportsAndPredictions() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let base = URL(fileURLWithPath: root).appendingPathComponent("20261125-analysis-components")
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: path) }
        for (sample, command, reportCount) in [
            ("binary-factorial-analysis/FoodSpoilageBinaryFactorial", "BFFACTORIAL", 1),
            ("binary-screening-effects/PlackettBurman-BSCREEN", "BSCREEN", 2),
            ("factorial-marginal-means/FoodSpoilageMarginalMeans", "BFFACTORIAL", 1),
            ("general-full-factorial/binary-analysis/BinaryFactorialFit", "BGFACTORIAL", 1),
            ("stored-general-full-factorial/Blocked-Factorial-Prediction", "BGFACTORIAL", 1)
        ] {
            var project = try WorkbookReading.openProject(base.appendingPathComponent(sample + ".sigmatab"))
            let source = project.runs.filter { $0.binaryFactorialAnalysis != nil }
            XCTAssertEqual(source.count, reportCount)
            for stale in [false, true] {
                if stale {
                    for i in project.workbook.sheets.indices { project.workbook.sheets[i].dataRevision = UUID() }
                }
                let message = MinitabProjectWriting.graphSummaryWarning(for: project) ?? ""
                XCTAssertTrue(message.contains(command), sample)
                let file = try MinitabProjectWriting.fileContents(project)
                XCTAssertNil(file.compatibilityWarning, sample)
                try file.data.write(to: path)
                project = try WorkbookReading.openProject(path)
                let restored = project.runs.filter { $0.binaryFactorialAnalysis != nil }
                XCTAssertEqual(restored.count, reportCount, sample)
                guard restored.count == reportCount else { break }
                for (original, run) in zip(source, restored) {
                    XCTAssertEqual(run.binaryFactorialAnalysis, original.binaryFactorialAnalysis)
                    XCTAssertEqual(run.inputs, original.inputs)
                    XCTAssertEqual(run.parameters, original.parameters)
                    XCTAssertEqual(run.predictionFit, original.predictionFit)
                    XCTAssertEqual(project.isOutdated(run), stale)
                    XCTAssertNil(run.minitabTables)
                    if sample.hasSuffix("Blocked-Factorial-Prediction"), !stale {
                        let model = try XCTUnwrap(run.binaryFactorialAnalysis?.predictionModel)
                        let prediction = try model.predict([.number(3), .number(2)])
                        XCTAssertEqual(prediction.probability, 0.3591829786205578, accuracy: 1e-10)
                    }
                    let text = try ResultOutputExport.plainText(run)
                    XCTAssertTrue(text.contains("Кодированные коэффициенты") && text.contains("Анализ девианса"))
                    if original.binaryFactorialAnalysis?.means?.isEmpty == false {
                        XCTAssertTrue(text.contains("Подогнанные средние"))
                    }
                }
            }
        }
    }

    func testTraySealBinaryResponseSurfaceCommandStoresAndRestoresFittedModel() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES"] else {
            throw XCTSkip("MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES is not set")
        }
        let source = try WorkbookReading.openProject(URL(fileURLWithPath: path).appendingPathComponent("TraySeal.MWX"))
        let sheet = try XCTUnwrap(source.workbook.sheets.first)
        let outcome = try SessionCommands.execute("""
        BRSREG;
          RESPONSE C8 C9;
          FACTOR C5-C7;
          TERMS C5 C6 C7 C5*C5 C6*C6 C7*C7 C5*C6 C5*C7 C6*C7;
          LEVELS 1.5 3.5, 220 270, 50 65;
          INUNIT 1;
          EVNAME "Event";
          GPARETO;
          GFOURPACK;
          SECOEFFICIENTS C10;
          FITS C11;
          XMATRIX M1.
        PREDICT C8;
          KPREDICTORS 2.5 245 57.5.
        """, workbook: source.workbook, sheetID: sheet.id)
        XCTAssertNil(outcome.issue, outcome.issue ?? "")
        let report = try XCTUnwrap(outcome.reports.first)
        let result = try XCTUnwrap(report.binaryFactorialAnalysis)
        XCTAssertEqual(result.title, "Анализ бинарного отклика плана поверхности")
        XCTAssertEqual(result.fit.events, 9_637)
        XCTAssertEqual(result.fit.trials, 12_000)
        XCTAssertEqual(result.fit.coefficients[0].estimate, 3.0207503969, accuracy: 1e-8)
        let deviance = try XCTUnwrap(result.fit.factorial?.deviance.first { $0.name == "Ошибка" })
        XCTAssertEqual(deviance.deviance, 23.40427114, accuracy: 1e-8)
        XCTAssertEqual(result.graphs, FactorialAnalysis.Graph.residuals.union([.pareto]))
        XCTAssertEqual(try XCTUnwrap(outcome.worksheet.columns.first { $0.id == "C11" }?.values.first?.number),
                       0.6856417168, accuracy: 1e-9)
        XCTAssertEqual(try outcome.worksheet.matrixColumns(1).count, 10)
        let prediction = try XCTUnwrap(outcome.reports.last?.generalizedPrediction)
        guard case .fitted(let estimate) = prediction.rows.first else { return XCTFail("Missing fitted probability") }
        XCTAssertEqual(estimate.fit, 0.9535028058, accuracy: 1e-8)

        let project = SigmaProject(workbook: outcome.workbook, runs: [report])
        XCTAssertFalse(project.isOutdated(report))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let restored = try WorkbookReading.openProject(file)
        XCTAssertEqual(restored.runs.first?.binaryFactorialAnalysis, result)
        XCTAssertEqual(restored.runs.first?.predictionFit, report.predictionFit)
    }

    func testBinaryResponseSurfaceGroupsCategoricalContrastsAndUsesLevelLabels() throws {
        let values: [[Double]] = [
            [-1, 1, -1, 1, -1, 1, -1, 1, -1, 1, -1, 1],
            [-1, -1, 1, 1, -1, -1, 1, 1, -1, -1, 1, 1],
            [1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3],
            [25, 32, 28, 38, 46, 54, 52, 63, 67, 75, 72, 82],
            Array(repeating: 100, count: 12)
        ]
        let columns = zip(["A", "B", "Material code", "Events", "Trials"], values).enumerated().map { index, column in
            Column(id: "C\(index + 1)", name: column.0, kind: .numeric, values: column.1.map(Cell.number))
        }
        let sheet = Worksheet(id: 1, name: "Surface", rowCount: 12, columns: columns)
        let result = try SessionCommands.execute("""
        BRSREG;
          RESPONSE C4 C5;
          FACTOR C1 C2;
          CFACTOR C3;
          CNUM 3;
          CLEVELS "Acrylic" "Nylon" "Polyester";
          INUNIT 0;
          TERMS C1 C2 C3.
        """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue, result.issue ?? "")
        let fit = try XCTUnwrap(result.reports.first?.binaryFactorialAnalysis)
        XCTAssertEqual(fit.fit.factorial?.deviance.first { $0.name == "Material code" }?.df, 2)
        let model = try XCTUnwrap(fit.predictionModel)
        XCTAssertEqual(model.predictors.last?.levels, ["Acrylic", "Nylon", "Polyester"].map(Cell.text))
        for (index, label) in ["Acrylic", "Nylon", "Polyester"].enumerated() {
            let estimated = try model.predict([.number(-1), .number(-1), .text(label)])
            XCTAssertEqual(estimated.probability, fit.fit.observations[index * 4].probability, accuracy: 1e-12)
        }
    }

    func testPretzelColorEffectsAndCandidates() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_BINARY_SCREEN_EFFECTS"] else {
            throw XCTSkip("MINITAB_BINARY_SCREEN_EFFECTS is not set")
        }
        struct Reference: Decodable {
            let included: [String: Double]
            let omitted: [String: Double]
            let threshold: Double
        }
        let root = URL(fileURLWithPath: folder)
        let url = root.deletingLastPathComponent().appending(path: "binary-definitive-screening/PretzelColor.MWX")
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: root.appending(path: "reference.json")))
        let source = try WorkbookReading.openProject(url)
        let script = try String(contentsOf: root.appending(path: "Pretzel-Effects.mtb"), encoding: .utf8)
        let outcome = try SessionCommands.execute(script, workbook: source.workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.count, 2)
        let modelOnly = try XCTUnwrap(outcome.reports.first?.binaryFactorialAnalysis?.screeningEffects)
        XCTAssertEqual(modelOnly.graphs, FactorialAnalysis.Graph.effects)
        XCTAssertEqual(Set(modelOnly.effects.map(\.label)), Set(reference.included.keys))
        XCTAssertEqual(modelOnly.margin, reference.threshold, accuracy: 1e-8)
        let all = try XCTUnwrap(outcome.reports.last?.binaryFactorialAnalysis?.screeningEffects)
        XCTAssertEqual(all.graphs, [.pareto])
        XCTAssertEqual(all.effects.count, reference.included.count + reference.omitted.count)
        for effect in all.effects {
            let expected = try XCTUnwrap(reference.included[effect.label] ?? reference.omitted[effect.label])
            XCTAssertEqual(try XCTUnwrap(effect.statistic), expected, accuracy: 2e-6, effect.label)
            XCTAssertEqual(effect.includedInModel, reference.included[effect.label] != nil)
        }
        let saved = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(saved.encode()), saved)
    }

    func testPlackettBurmanBinaryScreeningFitsCurvatureAndUsesSelectionThreshold() throws {
        var workbook = Workbook(name: "DOE", sheets: [])
        let id = try workbook.addSheet(name: "Test")
        let outcome = try SessionCommands.execute("""
            PBDESIGN 3 12;
              CENTER 2;
              LEVELS -1 1 "Cold" "Hot" -1 1;
              DESIGN;
              BRIEF 0.
            LET C8 = 10 + 2 * C5 - C7 + 3 * (1 - C3)
            LET C9 = 20 + 0 * C2
            BSCREEN;
              RESPONSE C8 C9;
              TERMS C5 C6 C7 C3;
              GALLEFFECTS 2.
            BSCREEN;
              RESPONSE C8 C9;
              TERMS C5 C6 C7 C3;
              FORWARD;
              AENTER .10;
              FORCE C3;
              GALLEFFECTS 2;
              GHALF.
            """, workbook: workbook, sheetID: id)
        XCTAssertNil(outcome.issue)
        let fit = try XCTUnwrap(outcome.reports.first?.binaryFactorialAnalysis)
        XCTAssertEqual(fit.title, BinaryFactorialAnalysis.plackettBurmanTitle)
        XCTAssertEqual(fit.fit.trials, 320)
        XCTAssertGreaterThan(try XCTUnwrap(fit.fit.coefficients.first { $0.term == "Кривизна" }).estimate, 0)
        let effects = try XCTUnwrap(fit.screeningEffects)
        XCTAssertFalse(effects.effects.contains { $0.label == "AA" || $0.label == "CC" })
        let selected = try XCTUnwrap(outcome.reports.last?.binaryFactorialAnalysis?.screeningEffects)
        XCTAssertEqual(selected.graphs, [.halfNormal])
        XCTAssertEqual(selected.alpha, 0.1, accuracy: 1e-12)
        XCTAssertEqual(selected.margin, 1.64485362695147, accuracy: 1e-9)
        XCTAssertEqual(Set(selected.effects.map(\.label)), Set(["A", "B", "C"]))
    }

    func testPublishedPretzelColorBinaryScreeningSelectionAndPrediction() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_BINARY_DSD_SAMPLES"] else {
            throw XCTSkip("MINITAB_BINARY_DSD_SAMPLES is not set")
        }
        let root = URL(fileURLWithPath: folder)
        let source = try WorkbookReading.openProject(root.appending(path: "PretzelColor.MWX"))
        let script = try String(contentsOf: root.appending(path: "Pretzel-Color.mtb"), encoding: .utf8)
        let outcome = try SessionCommands.execute(script, workbook: source.workbook, sheetID: 0)
        XCTAssertNil(outcome.issue)
        let result = try XCTUnwrap(outcome.reports.first?.binaryFactorialAnalysis)
        XCTAssertEqual(result.screening, true)
        XCTAssertEqual(result.fit.events, 4235)
        XCTAssertEqual(result.fit.trials, 5000)
        XCTAssertEqual(try XCTUnwrap(result.fit.aicc), 243.22914626776117, accuracy: 1e-8)
        let expected = [2.393538355231725, 0.7349272492170443, 0.5451091061383961, -0.38448470181679, -0.5105758127329009]
        XCTAssertEqual(result.fit.coefficients.count, expected.count)
        for (coefficient, reference) in zip(result.fit.coefficients, expected) {
            XCTAssertEqual(coefficient.estimate, reference, accuracy: 1e-7)
        }
        let model = try XCTUnwrap(result.predictionModel)
        XCTAssertEqual(model.predictors.map(\.id), ["C9", "C12"])
        XCTAssertEqual(try model.predict([.number(3), .number(142)]).probability, 0.9163332418086206, accuracy: 1e-8)
        let saved = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(saved.encode()), saved)
        let stored = try XCTUnwrap(outcome.worksheet.columns.first { $0.id == "C18" })
        XCTAssertEqual(try XCTUnwrap(stored.values.first?.number), 0.9375818293412842, accuracy: 1e-8)
        let doe = try XCTUnwrap(MinitabFactorialDesignFormat.encode(outcome.worksheet))
        XCTAssertEqual((doe["CDesign"] as? [String: Any])?["Replicates"] as? Int, 2)
        let increment = try SessionCommands.execute("""
            BSCREEN;
              RESPONSE C16 C17;
              TERMS C9;
              INCREMENT 1 1 1 1 4 1 1 1 1 1 1.
            """, workbook: source.workbook, sheetID: 0)
        XCTAssertNil(increment.issue)
        let single = try XCTUnwrap(increment.reports.first?.binaryFactorialAnalysis)
        XCTAssertEqual(try XCTUnwrap(single.odds.first?.ratio), exp(2 * single.fit.coefficients[1].estimate), accuracy: 1e-10)
    }

    func testPublishedFoodSpoilageCommandStoresAnalysisAndMatrices() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_BINARY_FACTORIAL_SAMPLES"] else {
            throw XCTSkip("MINITAB_BINARY_FACTORIAL_SAMPLES is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: directory).appendingPathComponent("FoodSpoilage.MWX"))
        let source = project.workbook.sheets[0]
        let command = """
            BFFACTORIAL;
              RESPONSE C9 C10;
              FACTOR C5-C8;
              TERMS C5 C6 C7 C8 C5*C6 C5*C7 C5*C8 C6*C7 C6*C8 C7*C8;
              EVNAME "Event";
              GPARETO;
              EFFECTS C11;
              FITS C12;
              XMATRIX M1;
              XPWXINVERSE M2.
            """
        let run = try SessionCommands.execute(command, workbook: project.workbook, sheetID: source.id)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.reports.count, 1)
        XCTAssertEqual(run.worksheet.columns.first { $0.id == "C11" }?.sampleNumbers.count, 10)
        XCTAssertEqual(run.worksheet.columns.first { $0.id == "C12" }?.sampleNumbers.count, 16)
        XCTAssertEqual(run.worksheet.storedMatrixIDs, [1, 2])
        let report = try XCTUnwrap(run.reports.first)
        let result = try XCTUnwrap(report.binaryFactorialAnalysis)
        let stats = try XCTUnwrap(result.fit.factorial)
        let hosmer = try XCTUnwrap(stats.hosmer)
        XCTAssertEqual(hosmer.df, 6)
        XCTAssertEqual(hosmer.statistic, 0.09573954645178585, accuracy: 1e-9)
        XCTAssertEqual(stats.hosmerTable.map(\.count), Array(repeating: 2, count: 8))
        XCTAssertEqual(result.fit.events, 506)
        XCTAssertEqual(result.fit.trials, 7988)
        XCTAssertEqual(result.fit.aic, 105.98, accuracy: 0.005)
        XCTAssertEqual(result.fit.bic, 114.48, accuracy: 0.005)
        XCTAssertEqual(try XCTUnwrap(stats.deviance.first?.deviance), 46.2130, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(stats.vif[1]), 1.03, accuracy: 0.005)
        let matrix = try run.worksheet.matrixColumns(2)
        XCTAssertEqual(try XCTUnwrap(matrix[0].values[0].number), pow(result.fit.coefficients[0].standardError, 2), accuracy: 1e-12)
        let saved = SigmaProject(workbook: run.workbook, runs: run.reports)
        let reopened = try SigmaProject.decode(saved.encode())
        XCTAssertEqual(reopened, saved)
        XCTAssertFalse(reopened.isOutdated(report))
    }

    func testRepeatedFactorPatternsStayTogetherForHosmerAndSequentialDeviancesAdd() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_BINARY_FACTORIAL_SAMPLES"] else {
            throw XCTSkip("MINITAB_BINARY_FACTORIAL_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: directory).appendingPathComponent("FoodSpoilage.MWX")
        let sheet = try WorkbookReading.read(file).sheets[0]
        var columns = sheet.columns
        var options = BinaryFactorialAnalysis.Options()
        options.model.terms = try FactorialAnalysis.factorialTerms(Array(columns[4...7]).map(\.id), through: 2)
        options.sequential = true
        let baseline = try BinaryFactorialAnalysis.fit(response: columns[8], trials: columns[9], factors: Array(columns[4...7]),
                                                       options: options).result
        for i in columns.indices { columns[i].values.append(columns[i].values[0]) }
        columns[8].values[0] = .number(10)
        columns[8].values[16] = .number(10)
        columns[9].values[0] = .number(250)
        columns[9].values[16] = .number(250)
        let split = try BinaryFactorialAnalysis.fit(response: columns[8], trials: columns[9], factors: Array(columns[4...7]),
                                                    options: options).result
        let original = try XCTUnwrap(baseline.fit.factorial), repartitioned = try XCTUnwrap(split.fit.factorial)
        XCTAssertEqual(try XCTUnwrap(original.hosmer?.statistic), try XCTUnwrap(repartitioned.hosmer?.statistic), accuracy: 1e-10)
        XCTAssertEqual(repartitioned.hosmerTable.map(\.count), Array(repeating: 2, count: 8))
        XCTAssertEqual(repartitioned.deviance.dropFirst().dropLast(2).map(\.deviance).reduce(0, +),
                       try XCTUnwrap(repartitioned.deviance.first?.deviance), accuracy: 1e-9)

        options.model.terms = [RegressionTerm([columns[4].id]), RegressionTerm([columns[5].id])]
        options.pearson = true
        options.model.intervalType = -1
        var weight = columns[9]
        weight.id = "C99"
        weight.values = Array(repeating: .number(0.5), count: 17)
        weight.values[16] = .number(0)
        let reduced = try BinaryFactorialAnalysis.fit(response: columns[8], trials: columns[9], factors: Array(columns[4...7]),
                                                      weight: weight, options: options).result
        XCTAssertEqual(reduced.fit.observations.count, 16)
        XCTAssertEqual(reduced.fit.trials, 7738)
        XCTAssertEqual(reduced.fit.model.intervalKind, .lower)
        XCTAssertEqual(reduced.fit.factorial?.hosmerTable.map(\.count), [1, 1, 1, 1])
        XCTAssertEqual(reduced.fit.goodnessOfFit.first?.df, 13)
        XCTAssertNotNil(reduced.residual(at: 0, as: .deleted))
        XCTAssertEqual(reduced.values(for: .fits).last, .missing)
    }

    func testPublishedFittedMeansAreStoredInTermOrder() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_BINARY_FACTORIAL_SAMPLES"] else {
            throw XCTSkip("MINITAB_BINARY_FACTORIAL_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: directory).appendingPathComponent("FoodSpoilage.MWX")
        let project = try WorkbookReading.openProject(file)
        let source = project.workbook.sheets[0]
        let run = try SessionCommands.execute("""
            BFFACTORIAL;
              RESPONSE C9 C10;
              FACTOR C5-C8;
              TERMS C5 C6 C7 C8 C5*C6 C5*C7 C5*C8 C6*C7 C6*C8 C7*C8;
              MEANS C5 C6 C7 C8 C7*C8;
              TMEANS;
              SMEANS C11.
            """, workbook: project.workbook, sheetID: source.id)
        XCTAssertNil(run.issue)
        let stored = try XCTUnwrap(run.worksheet.columns.first { $0.id == "C11" })
        let means = try XCTUnwrap(run.reports.first?.binaryFactorialAnalysis?.means)
        let published = [0.04918, 0.07501, 0.05387, 0.06860, 0.05291, 0.06983, 0.06406, 0.05774,
                         0.06005, 0.06833, 0.04659, 0.07135]
        let errors = [0.00345, 0.00422, 0.00364, 0.00406, 0.00360, 0.00410, 0.00393, 0.00379,
                      0.00535, 0.00570, 0.00475, 0.00582]
        XCTAssertEqual(stored.dataRowCount, published.count)
        XCTAssertEqual(means.count, published.count)
        for (actual, expected) in zip(stored.numbers, published) {
            XCTAssertEqual(try XCTUnwrap(actual), expected, accuracy: 0.000005)
        }
        for (mean, expected) in zip(means, errors) {
            XCTAssertEqual(try XCTUnwrap(mean.standardError), expected, accuracy: 0.000005)
        }
        XCTAssertEqual(means.suffix(4).map(\.levels), [[5, 10], [50, 10], [5, 20], [50, 20]].map { $0.map(Cell.number) })
        let saved = SigmaProject(workbook: run.workbook, runs: run.reports)
        let reopened = try SigmaProject.decode(saved.encode())
        XCTAssertEqual(reopened, saved)
        let outcome = try SessionCommands.execute("""
            PREDICT C9;
              CPREDICTORS C5-C8.
            """, workbook: reopened.workbook, sheetID: source.id, availableModels: reopened.runs)
        XCTAssertNil(outcome.issue)
        let batch = try XCTUnwrap(outcome.reports.first?.generalizedPrediction)
        let result = try XCTUnwrap(reopened.runs.first?.binaryFactorialAnalysis)
        XCTAssertEqual(batch.fittedCount, result.fit.observations.count)
        for observation in result.fit.observations {
            XCTAssertEqual(try XCTUnwrap(batch.rows[observation.row - 1].estimate?.fit), observation.probability, accuracy: 1e-10)
        }
    }
}
