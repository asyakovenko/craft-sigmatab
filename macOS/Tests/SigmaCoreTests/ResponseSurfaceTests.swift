import XCTest
@testable import SigmaCore

final class ResponseSurfaceTests: XCTestCase {
    func testMPXRetainsSurfaceCoordinatesFixedFactorsAndHoles() throws {
        let x = ResponseSurfaceGrid.Axis(id: "C1", name: "Температура", lower: 120, upper: 180)
        let y = ResponseSurfaceGrid.Axis(id: "C2", name: "Давление", lower: 1, upper: 2)
        let grid = ResponseSurfaceGrid(x: x, y: y, response: "Отклик", fixed: ["Время = 5"],
                                       values: [[1, nil], [0, 7]])
        let coordinates = try XCTUnwrap(grid.exportTables.last)
        XCTAssertEqual(coordinates.headers, [x.name, y.name, grid.response])
        XCTAssertEqual(coordinates.rows, [
            [.number(120), .number(1), .number(1)], [.number(180), .number(1), .missing],
            [.number(120), .number(2), .number(0)], [.number(180), .number(2), .number(7)]
        ])
        let sheet = Worksheet(id: 0, name: "План", rowCount: 2, columns: [
            Column(id: x.id, name: x.name, kind: .numeric, values: [.number(120), .number(180)]),
            Column(id: y.id, name: y.name, kind: .numeric, values: [.number(1), .number(2)])
        ])
        let workbook = Workbook(name: "План", sheets: [sheet])
        let model = AnalysisRun(title: "Модель", worksheet: sheet.name, worksheetID: sheet.id,
                                worksheetRevision: sheet.dataRevision, inputs: [], metrics: [])
        var project = SigmaProject(workbook: workbook, runs: [grid.report(for: model)])
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: path) }
        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: path)
            project = try WorkbookReading.openProject(path)
            XCTAssertEqual(project.runs.count, 1)
            let report = try XCTUnwrap(project.runs.first)
            XCTAssertEqual(report.surfacePlot, grid)
            XCTAssertNil(report.minitabTables)
            XCTAssertEqual(project.isOutdated(report), stale)
            let text = try ResultOutputExport.plainText(report)
            XCTAssertTrue(text.contains("Время = 5") && text.contains("Отклик"))
        }
    }

    func testMPXRetainsSurfaceAndScreeningReportsAlongsideWorksheetModels() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let base = URL(fileURLWithPath: root).appendingPathComponent("20261125-analysis-components")
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: path) }
        for (sample, count) in [
            ("definitive-screening-creation/Ultrasonic-Generated", 2),
            ("definitive-screening-mixed/Catalyst-Design", 1),
            ("definitive-screening-selection/Ultrasonic-Selection", 3),
            ("definitive-screening/Ultrasonic-CDSD-Craft", 1),
            ("definitive-screening/Ultrasonic-MDESIGN-Craft", 1),
            ("definitive-screening/Ultrasonic-MOVERCONT-Craft", 1),
            ("definitive-screening/Ultrasonic-Screening", 2),
            ("plackett-burman-analysis/PlackettBurman-Curvature", 2),
            ("plackett-burman-analysis/PlackettBurman-SCREEN", 1),
            ("response-surface-designs/SealStrength-Custom-Craft", 1),
            ("response-surface-designs/SealStrength", 1),
            ("response-surface-export/SealStrength-FACPLOT-Craft", 1),
            ("screening-effects/Ultrasonic-Effects", 3)
        ] {
            var project = try WorkbookReading.openProject(base.appendingPathComponent(sample + ".sigmatab"))
            let source = project.runs.filter { $0.regression != nil }
            XCTAssertEqual(source.count, count, sample)
            let message = MinitabProjectWriting.graphSummaryWarning(for: project) ?? ""
            XCTAssertTrue(message.contains(sample.hasPrefix("response-surface") ? "RSREG" : "SCREEN"))
            var nativeModels: [LinearRegressionModel]?
            for stale in [false, false, true] {
                if stale {
                    for i in project.workbook.sheets.indices { project.workbook.sheets[i].dataRevision = UUID() }
                }
                let file = try MinitabProjectWriting.fileContents(project)
                try file.data.write(to: path)
                project = try WorkbookReading.openProject(path)
                let reports = project.runs.filter { $0.regression != nil }
                XCTAssertEqual(reports.count, count, sample)
                guard reports.count == count else { break }
                XCTAssertNil(file.compatibilityWarning, sample)
                if !stale {
                    let models = project.runs.filter { $0.regression == nil }.compactMap { $0.storedResponseSurface ?? $0.storedFactorialRegression }
                    if let nativeModels { XCTAssertEqual(models, nativeModels, sample) }
                    nativeModels = models
                }
                if sample.hasSuffix("Ultrasonic-Selection"), !stale {
                    let point: [Cell] = [.number(0.55), .number(5.5)]
                    let first = try XCTUnwrap(reports.first?.regression).model.predict(point)
                    let last = try XCTUnwrap(reports.last?.regression).model.predict(point)
                    XCTAssertEqual(first.value, 615.1, accuracy: 1e-8)
                    XCTAssertEqual(last.value, 657.8058823529412, accuracy: 1e-8)
                }
                for (report, original) in zip(reports, source) {
                    XCTAssertEqual(report.regression, original.regression)
                    XCTAssertEqual(report.responseSurface, original.responseSurface)
                    XCTAssertEqual(report.definitiveScreening, original.definitiveScreening)
                    XCTAssertEqual(report.storedFactorialRegression, original.storedFactorialRegression)
                    XCTAssertEqual(report.inputs, original.inputs)
                    XCTAssertEqual(report.parameters, original.parameters)
                    XCTAssertEqual(project.isOutdated(report), stale)
                    XCTAssertNil(report.minitabTables)
                    let text = try ResultOutputExport.plainText(report)
                    XCTAssertTrue(text.contains("Коэффициенты") && text.contains("ANOVA"))
                }
            }
        }
    }

    func testScreeningEffectsMatchPublishedUltrasonicDesign() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_SCREEN_EFFECTS"] else {
            throw XCTSkip("MINITAB_SCREEN_EFFECTS is not set")
        }
        struct Reference: Decodable {
            let df: Int
            let margin: Double
            let model: [String]
            let statistics: [String: Double]
        }
        let root = URL(fileURLWithPath: folder)
        let source = root.deletingLastPathComponent().appending(path: "definitive-screening/ultrasonic_cleaner.MWX")
        let original = try WorkbookReading.openProject(source)
        let command = try String(contentsOf: root.appending(path: "Ultrasonic-Effects.mtb"), encoding: .utf8)
        let cases = try JSONDecoder().decode([String: Reference].self, from: Data(contentsOf: root.appending(path: "reference.json")))
        let run = try SessionCommands.execute(command, workbook: original.workbook, sheetID: 0)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.reports.count, 3)
        for (report, name) in zip(run.reports, ["main", "without_b", "probability"]) {
            let fit = try XCTUnwrap(report.regression)
            let effects = try XCTUnwrap(fit.screeningEffects)
            let reference = try XCTUnwrap(cases[name])
            XCTAssertEqual(fit.errorDF, reference.df)
            XCTAssertEqual(effects.margin, reference.margin, accuracy: 1e-9)
            XCTAssertEqual(effects.graphs, name == "probability" ? FactorialAnalysis.Graph.effects : [.pareto])
            let actual = Dictionary(uniqueKeysWithValues: effects.effects.map { ($0.label, $0) })
            XCTAssertEqual(Set(actual.keys), Set(reference.statistics.keys))
            for (label, expected) in reference.statistics {
                let effect = try XCTUnwrap(actual[label])
                XCTAssertEqual(try XCTUnwrap(effect.statistic), expected, accuracy: 1e-8, label)
                XCTAssertEqual(effect.includedInModel, reference.model.contains(label), label)
            }
        }
        let project = SigmaProject(workbook: run.workbook, runs: run.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let stepwise = try SessionCommands.execute("""
            SCREEN;
              RESPONSE C12;
              TERMS C5 C6 C7 C8 C9 C10 C11;
              FORWARD;
              AENTER .05;
              GALLEFFECTS 2;
              GHALF.
            """, workbook: original.workbook, sheetID: 0)
        XCTAssertNil(stepwise.issue)
        let chosen = try XCTUnwrap(stepwise.reports.first?.regression?.screeningEffects)
        XCTAssertEqual(chosen.alpha, 0.05, accuracy: 1e-12)
        XCTAssertEqual(chosen.graphs, [.halfNormal])
        XCTAssertEqual(Set(chosen.effects.map(\.label)), Set(["A", "B", "C", "D", "E", "F", "G"]))
        XCTAssertEqual(Set(chosen.effects.filter { $0.includedInModel == true }.map(\.label)), Set(["A", "D"]))
    }

    func testScreeningSelectionAndNativePredictionTransfer() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_DSD_SELECTION"] else {
            throw XCTSkip("MINITAB_DSD_SELECTION is not set")
        }
        struct Reference: Decodable {
            struct Fit: Decodable {
                let terms: [[Int]]
                let coefficients: [Double]
                let fitted: [Double]
                let s: Double
                let aicc: Double?
                let bic: Double
            }
            let steps: [Fit]
            let selectedStep: Int
        }
        let root = URL(fileURLWithPath: folder)
        let path = root.deletingLastPathComponent().appending(path: "definitive-screening/ultrasonic_cleaner.MWX")
        let original = try WorkbookReading.openProject(path)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let expected = try decoder.decode([String: Reference].self, from: Data(contentsOf: root.appending(path: "independent-selection.json")))
        for (key, scriptName) in [("aicc", "Ultrasonic-AICc.mtb"), ("bic", "Ultrasonic-BIC.mtb"), ("forward", "Ultrasonic-Forward.mtb")] {
            let script = try String(contentsOf: root.appending(path: scriptName), encoding: .utf8)
            let result = try SessionCommands.execute(script, workbook: original.workbook, sheetID: 0)
            XCTAssertNil(result.issue)
            let run = try XCTUnwrap(result.reports.first)
            let fit = try XCTUnwrap(run.regression)
            let path = try XCTUnwrap(fit.selection)
            let reference = try XCTUnwrap(expected[key])
            let selected = reference.steps[reference.selectedStep]
            XCTAssertEqual(path.selectedStep, reference.selectedStep, key)
            XCTAssertEqual(fit.model.explicitTerms?.map(\.predictorIDs), selected.terms.map { $0.map { "C\($0)" } }, key)
            XCTAssertEqual(fit.s, selected.s, accuracy: 1e-8, key)
            let step = path.steps[path.selectedStep]
            XCTAssertEqual(try XCTUnwrap(step.aicc), try XCTUnwrap(selected.aicc), accuracy: 1e-8, key)
            XCTAssertEqual(try XCTUnwrap(step.bic), selected.bic, accuracy: 1e-8, key)
            XCTAssertEqual(fit.coefficients.count, selected.coefficients.count)
            for (coefficient, estimate) in zip(fit.coefficients.map(\.estimate), selected.coefficients) {
                XCTAssertEqual(coefficient, estimate, accuracy: 1e-8, key)
            }
            for (value, estimate) in zip(fit.observations.map(\.fitted), selected.fitted) {
                XCTAssertEqual(value, estimate, accuracy: 1e-8, key)
            }
            XCTAssertEqual(Set(fit.model.surfaceCoding?.keys.map { $0 } ?? []), Set(fit.model.predictors.map(\.id)))
            if key == "aicc" {
                XCTAssertTrue(fit.anova.contains { $0.source == "Квадратичные члены" })
                let project = SigmaProject(workbook: result.workbook, runs: result.reports)
                XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
                let binary = try MinitabProjectWriting.encode(project)
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
                defer { try? FileManager.default.removeItem(at: url) }
                try binary.write(to: url)
                let recovered = try WorkbookReading.openProject(url)
                let model = try XCTUnwrap(recovered.runs.first?.storedResponseSurface)
                let prediction = try model.predict([.number(0.55), .number(5.5)])
                XCTAssertEqual(prediction.value, 615.1, accuracy: 1e-8)
            }
        }
        for command in ["STEPWISE;\nAENTER .05;\nAREMOVE .05.", "BACKWARD;\nAREMOVE .1."] {
            let run = try SessionCommands.execute("SCREEN;\nRESPONSE C12;\nFACTOR C5-C11;\n" + command,
                                                  workbook: original.workbook, sheetID: 0)
            XCTAssertNil(run.issue, command)
            XCTAssertEqual(run.reports.first?.regression?.model.predictors.map(\.id), ["C5", "C8"], command)
        }
        let forced = try SessionCommands.execute("""
            LET C13 = (C1/17)^2
            SCREEN;
              RESPONSE C12;
              COVARIATES C13;
              FORWARD;
              AENTER .05;
              FORCE C13.
            """, workbook: original.workbook, sheetID: 0)
        XCTAssertNil(forced.issue)
        let forcedModel = try XCTUnwrap(forced.reports.first?.regression?.model)
        XCTAssertTrue(forcedModel.predictors.contains { $0.id == "C13" })
        XCTAssertNil(forcedModel.surfaceCoding?["C13"])
    }

    func testMixedDefinitiveScreeningAgainstNativeRows() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_MIXED_DSD_MATRIX"] else {
            throw XCTSkip("MINITAB_MIXED_DSD_MATRIX is not set")
        }
        struct Probe: Decodable {
            let n: Int
            let categorical: [Int]
            let runs: [[Int]]
        }
        let data = try String(contentsOfFile: path, encoding: .utf8)
        let decoder = JSONDecoder()
        var checked = 0
        for row in data.split(whereSeparator: \.isNewline) {
            let probe = try decoder.decode(Probe.self, from: Data(row.utf8))
            let factors = DefinitiveScreeningDesign.factorNames.prefix(probe.n).map { TwoLevelFactorial.Factor($0) }
            var options = ResponseSurfaceDesign.Options(kind: .definitiveScreening, factors: factors)
            options.screeningCategoricalIndices = Set(probe.categorical)
            let result = try ResponseSurfaceDesign.make(options)
            XCTAssertEqual(result.baseRuns, probe.runs.count)
            for (index, native) in probe.runs.enumerated() {
                let columns = [0, 3, 2] + Array(4..<result.columns.count)
                let swift = columns.compactMap { result.columns[$0].values[index].number.flatMap(Int.init(exactly:)) }
                XCTAssertEqual(swift, native, "n=\(probe.n), categorical=\(probe.categorical), row=\(index + 1)")
            }
            checked += 1
        }
        XCTAssertGreaterThan(checked, 400)
    }

    func testMixedScreeningSessionAndWorksheetExchange() throws {
        let empty = Workbook(name: "DSD", sheets: [.init(id: 0, name: "Empty", rowCount: 0, columns: [])])
        let result = try SessionCommands.execute("""
            DSDESIGN 3;
              LEVELS 0 10 "Absent" "Present" .2 .3;
              FNAME "Heat" "Catalyst" "Pressure".
            """, workbook: empty, sheetID: 0)
        XCTAssertNil(result.issue)
        let sheet = result.worksheet
        let layout = try XCTUnwrap(sheet.responseSurfacePlan)
        XCTAssertEqual(layout.categorical, ["C6"])
        XCTAssertEqual(sheet.rowCount, 14)
        XCTAssertEqual(sheet.columns[2].values, [2, 2, 1, 1, 2, 2, 1, 1, 1, 1, 1, 1, 0, 0].map { .number(Double($0)) })
        XCTAssertEqual(Array(sheet.columns[5].values.suffix(2)), [.text("Absent"), .text("Present")])
        let response = try SessionCommands.execute("""
            LET C8 = 2 + 0.1*C5 + 2*C7 + IF(C6="Present",1,0)
            SCREEN;
              RESPONSE C8.
            """, workbook: result.workbook, sheetID: sheet.id)
        XCTAssertNil(response.issue)
        XCTAssertEqual(try XCTUnwrap(response.reports.last?.regression?.rSquared), 1, accuracy: 1e-12)

        let factors = (1...12).map { TwoLevelFactorial.Factor("Factor \($0)", low: .number(2), high: .number(7)) }
        var options = ResponseSurfaceDesign.Options(kind: .definitiveScreening, factors: factors)
        options.screeningCategoricalIndices = Set(factors.indices)
        let allCategorical = try ResponseSurfaceDesign.make(options)
        XCTAssertEqual(allCategorical.columns[2].values, Array(repeating: .number(1), count: 26))
        var book = empty
        _ = try allCategorical.store(in: &book, worksheetID: 0)
        for (workbook, expected) in [(result.workbook, layout), (book, allCategorical.layout)] {
            let row = try XCTUnwrap(workbook.sheets.first)
            let project = SigmaProject(workbook: workbook)
            for (data, suffix) in [(try MinitabWorksheetWriting.encode(row), "mwx"),
                                   (try MinitabProjectWriting.encode(project), "mpx")] {
                let path = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix)
                defer { try? FileManager.default.removeItem(at: path) }
                try data.write(to: path)
                let restored = try XCTUnwrap(WorkbookReading.openProject(path).workbook.sheets.first)
                XCTAssertEqual(restored.responseSurfacePlan, expected)
                XCTAssertEqual(restored.columns.map(\.values), row.columns.map(\.values))
            }
        }
    }

    func testDefinitiveScreeningCatalogAndRandomizedReplicates() throws {
        let available = [6, 8, 10, 12, 14, 16, 18, 20, 24, 26, 30, 32, 38, 42, 44, 48]
        XCTAssertEqual(DefinitiveScreeningDesign.factorNames.last, "xx")
        for order in available {
            let factors = DefinitiveScreeningDesign.factorNames.prefix(order).map { TwoLevelFactorial.Factor($0) }
            let plan = try ResponseSurfaceDesign.make(.init(kind: .definitiveScreening, factors: factors))
            XCTAssertEqual(plan.baseRuns, 2 * order + 1)
            let levels = plan.columns.dropFirst(4).map { $0.values.compactMap(\.number) }
            for (index, column) in levels.enumerated() {
                XCTAssertEqual(column.filter { $0 == 0 }.count, 3)
                XCTAssertEqual(column.reduce(0, +), 0)
                for earlier in levels.prefix(index) {
                    XCTAssertEqual(zip(column, earlier).reduce(0) { $0 + $1.0 * $1.1 }, 0)
                }
            }
        }

        let book = Workbook(name: "DSD", sheets: [.init(id: 0, name: "Empty", rowCount: 0, columns: [])])
        let script = """
            DSDESIGN 4;
              REPLICATES 2;
              REPLICATES 4;
              BLOCKS 2;
              RANDOMIZE 12345;
              BRIEF 0.
            """
        let outcome = try SessionCommands.execute(script, workbook: book, sheetID: 0)
        XCTAssertNil(outcome.issue)
        XCTAssertTrue(outcome.reports.isEmpty)
        let repeated = try SessionCommands.execute(script, workbook: book, sheetID: 0)
        XCTAssertEqual(repeated.worksheet.columns, outcome.worksheet.columns)
        let columns = outcome.worksheet.columns
        XCTAssertEqual(columns.count, 8)
        guard columns.count == 8 else { return }
        let standard = columns[0].values.compactMap(\.number)
        let blocks = columns[3].values.compactMap(\.number)
        XCTAssertEqual(standard.sorted(), (1...52).map(Double.init))
        XCTAssertEqual(columns[1].values, (1...52).map { .number(Double($0)) })
        XCTAssertEqual(Set(blocks.prefix(26)).count, 1)
        XCTAssertEqual(Set(blocks.suffix(26)).count, 1)
        XCTAssertEqual(Set(blocks).count, 2)
        XCTAssertTrue(zip(standard, blocks).allSatisfy { ($0 <= 26 ? 1 : 2) == $1 })
        let invalid = try SessionCommands.execute("DSDESIGN 4; REPLICATES 3; BLOCKS 2.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }

    func testCreateDefinitiveScreeningPlanInPublishedStandardOrder() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_DSD_SAMPLES"] else {
            throw XCTSkip("MINITAB_DSD_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("ultrasonic_cleaner.MWX")
        let original = try XCTUnwrap(WorkbookReading.openProject(source).workbook.sheets.first)
        let book = Workbook(name: "DSD", sheets: [.init(id: 0, name: "Empty", rowCount: 0, columns: [])])
        let result = try SessionCommands.execute("""
            DSDESIGN 7;
              LEVELS .1 1 .1 1 1 10 1 10 0 10 0 10 0 10;
              FNAME "Train" "Degas" "Burst" "Quiet" "Center" "Bandwidth" "Sweep";
              BRIEF 3.
            """, workbook: book, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 1)
        let generated = result.worksheet
        let standard = original.columns[0].values.compactMap(\.number)
        XCTAssertEqual(standard.count, 17)
        let order = standard.indices.sorted { standard[$0] < standard[$1] }
        XCTAssertEqual(generated.columns.count, 11)
        for index in [0, 2, 3] + Array(4...10) {
            XCTAssertEqual(generated.columns[index].values, order.map { original.columns[index].values[$0] })
        }
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let data = try MinitabProjectWriting.encode(project)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: path) }
        try data.write(to: path)
        let reopened = try XCTUnwrap(WorkbookReading.openProject(path).workbook.sheets.last)
        XCTAssertEqual(reopened.responseSurfacePlan, generated.responseSurfacePlan)
        XCTAssertEqual(reopened.columns.map(\.name), generated.columns.map(\.name))
        XCTAssertEqual(reopened.columns.map(\.values), generated.columns.map(\.values))
        XCTAssertEqual(reopened.columns.map(\.dataRowCount), generated.columns.map(\.dataRowCount))
    }

    func testUltrasonicScreeningPlanAnalysisAndNativeModelTransfer() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_DSD_SAMPLES"] else {
            throw XCTSkip("MINITAB_DSD_SAMPLES is not set")
        }
        let root = URL(fileURLWithPath: folder)
        let samples = try WorkbookReading.openProject(root.appendingPathComponent("ultrasonic_cleaner.MWX"))
        let original = try WorkbookReading.openProject(root.appendingPathComponent("ultrasonic_cleaner_model.MWX"))
        let worksheet = try XCTUnwrap(samples.workbook.sheets.first)
        let layout = try XCTUnwrap(worksheet.responseSurfacePlan)
        XCTAssertEqual(layout.kind, .definitiveScreening)
        XCTAssertEqual(layout.columns.factors, (5...11).map { "C\($0)" })
        XCTAssertEqual(layout.columns.levels["C5"], [.number(0.1), .number(1)])
        let published = try SessionCommands.execute("""
            SCREEN;
              RESPONSE C12;
              FACTOR C5-C11.
            """, workbook: samples.workbook, sheetID: worksheet.id)
        XCTAssertNil(published.issue)
        let fit = try XCTUnwrap(published.reports.first?.regression)
        XCTAssertEqual(fit.s, 50.9634, accuracy: 0.00005)
        XCTAssertEqual(fit.rSquared, 0.7256, accuracy: 0.00005)
        XCTAssertEqual(fit.errorDF, 9)
        XCTAssertEqual(fit.coefficients[1].estimate, 52.407142857142865, accuracy: 1e-9)

        let preserved = try XCTUnwrap(original.runs.first { $0.definitiveScreening == true })
        let reference = try XCTUnwrap(preserved.storedResponseSurface)
        XCTAssertEqual(reference.predictors.map(\.id), ["C5", "C7", "C8", "C9", "C11"])
        let point = [0.55, 5.5, 5.5, 5, 5].map(Cell.number)
        let expected = try reference.predict(point)
        XCTAssertEqual(expected.value, 617.1220183486239, accuracy: 1e-9)
        XCTAssertEqual(expected.standardError, 14.994285985556342, accuracy: 1e-9)
        let fitted = try SessionCommands.execute("""
            SCREEN;
              RESPONSE C12;
              TERMS C5 C7 C8 C9 C11 C11*C11 C7*C9;
              FITS C13.
            """, workbook: samples.workbook, sheetID: worksheet.id)
        XCTAssertNil(fitted.issue)
        XCTAssertEqual(fitted.reports.first?.definitiveScreening, true)
        let calculated = SigmaProject(workbook: fitted.workbook, runs: fitted.reports)
        for project in [try SigmaProject.decode(original.encode()), calculated] {
            let sheet = try XCTUnwrap(project.workbook.sheets.first)
            for (data, suffix) in [(try MinitabWorksheetWriting.encode(sheet, runs: project.runs), "mwx"),
                                   (try MinitabProjectWriting.encode(project), "mpx")] {
                let path = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix)
                defer { try? FileManager.default.removeItem(at: path) }
                try data.write(to: path)
                let reopened = try WorkbookReading.openProject(path)
                XCTAssertEqual(reopened.workbook.sheets.first?.responseSurfacePlan, layout)
                let model = try XCTUnwrap(reopened.runs.first { $0.definitiveScreening == true })
                if project.runs.first?.storedResponseSurface != nil {
                    XCTAssertEqual(model.minitabResponseSurfaceRecord, preserved.minitabResponseSurfaceRecord)
                }
                let prediction = try XCTUnwrap(model.storedResponseSurface).predict(point)
                XCTAssertEqual(prediction.value, expected.value, accuracy: 1e-9)
                XCTAssertEqual(prediction.meanUpper, expected.meanUpper, accuracy: 1e-9)
                let output = try SessionCommands.execute("""
                    PREDICT C12;
                      KPREDICTORS .55 5.5 5.5 5 5;
                      PFITS C14.
                    """, workbook: reopened.workbook, sheetID: 0, availableModels: reopened.runs)
                XCTAssertNil(output.issue)
                let column = try XCTUnwrap(output.worksheet.columns.first { $0.id == "C14" })
                XCTAssertEqual(try XCTUnwrap(column.numbers.first ?? nil), expected.value, accuracy: 1e-9)
            }
        }
    }

    func testRestoreSavedResponseSurfaceModelsWithNaturalUnits() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES"] else {
            throw XCTSkip("MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("SealStrength_model.MWX")
        let project = try WorkbookReading.openProject(url)
        XCTAssertEqual(project.runs.count, 2)
        let expected: [(String, [Double], [Double])] = [
            ("VarStrength", [200, 1, 95], [4.5328652056, 0.4707431618, 3.5590587814, 5.5066716298, 2.1472161873, 6.9185142238]),
            ("Strength", [200, 1, 125], [15.1372908102, 0.1046509858, 12.1967835113, 18.7867213401, 8.8405842760, 25.9188268467])
        ]
        for (name, point, values) in expected {
            let restored = try XCTUnwrap(project.runs.first { $0.inputs.first == name })
            let model = try XCTUnwrap(restored.storedResponseSurface)
            XCTAssertTrue(model.acceptsSurfaceInputs)
            XCTAssertEqual(model.responsePower, name == "Strength" ? 0 : nil)
            XCTAssertEqual(model.predictors.map(\.id), name == "Strength" ? ["C5", "C6", "C7"] : ["C5", "C6", "C8"])
            let prediction = try model.predict(point.map(Cell.number))
            let actual = [prediction.value, prediction.standardError, prediction.meanLower, prediction.meanUpper,
                          prediction.predictionLower, prediction.predictionUpper]
            for (value, reference) in zip(actual, values) {
                XCTAssertEqual(value, reference, accuracy: 1e-8, name)
            }
            XCTAssertEqual(restored.minitabTables?.first?.rows.count, name == "Strength" ? 7 : 8)
            let x = ResponseSurfaceGrid.Axis(id: "C5", name: "HotBarT", lower: 150, upper: 200)
            let y = ResponseSurfaceGrid.Axis(id: "C6", name: "DwelTime", lower: 0.5, upper: 1)
            let grid = try ResponseSurfaceGrid.make(model: model, x: x, y: y,
                                                    fixed: [model.predictors[2].id: .number(point[2])])
            XCTAssertEqual(try XCTUnwrap(grid.values.last?.last ?? nil), prediction.value, accuracy: 1e-12, name)
            var withPlot = project
            withPlot.runs.append(grid.report(for: restored))
            XCTAssertEqual(try SigmaProject.decode(withPlot.encode()), withPlot)
        }
        XCTAssertFalse(project.workbook.unhandled.contains { $0.contains("модели без импорта") })
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testPredictStoresBothScalesForLogTransformedStrength() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES"] else {
            throw XCTSkip("MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("SealStrength_model.MWX")
        let project = try WorkbookReading.openProject(source)
        let outcome = try SessionCommands.execute("""
            PREDICT 'Strength';
              KPREDICTORS 200 1 125;
              PFITS C40;
              BPFITS C41;
              PLIMITS C42 C43;
              BPLIMITS C44 C45.
            """, workbook: project.workbook, sheetID: 0, availableModels: project.runs)
        XCTAssertNil(outcome.issue)
        let estimate = try XCTUnwrap(outcome.reports.first?.generalizedPrediction?.rows.first?.estimate)
        XCTAssertEqual(estimate.fit, 15.1372908102, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(estimate.predictionUpper), 25.9188268467, accuracy: 1e-8)
        let raw = try XCTUnwrap(estimate.modelScale)
        let expected = [log(15.1372908102), 15.1372908102, raw.predictionLower, raw.predictionUpper, 8.840584276, 25.9188268467]
        for (id, reference) in zip(40...45, expected) {
            let column = try XCTUnwrap(outcome.worksheet.columns.first { $0.id == "C\(id)" })
            XCTAssertEqual(try XCTUnwrap(column.values.first?.number), reference, accuracy: 1e-8)
        }
    }

    func testOptimizeTwoStoredResponsesOverSharedFactors() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES"] else {
            throw XCTSkip("MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent("SealStrength_model.MWX")
        var project = try WorkbookReading.openProject(url)
        let strength = try XCTUnwrap(project.runs.compactMap(\.storedResponseSurface).first { $0.response == "Strength" })
        let variation = try XCTUnwrap(project.runs.compactMap(\.storedResponseSurface).first { $0.response == "VarStrength" })
        let targets: [ResponseOptimizer.Target] = [
            .init(model: strength, goal: .target, lower: 24, target: 26, upper: 28),
            .init(model: variation, goal: .minimize, target: 0.8, upper: 2.3355)
        ]
        let factors: [ResponseOptimizer.Factor] = [
            .init(id: "C5", name: "HotBarT", domain: .range(125, 225)),
            .init(id: "C6", name: "DwelTime", domain: .range(0.25, 1.25)),
            .init(id: "C7", name: "HotBarP", domain: .range(0, 200)),
            .init(id: "C8", name: "MatTemp", domain: .range(50, 150))
        ]
        let result = try ResponseOptimizer.optimize(targets: targets, factors: factors)
        XCTAssertEqual(result.optimum.desirability, 1, accuracy: 1e-7)
        XCTAssertEqual(result.optimum.responses[0].value, 26, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(result.optimum.responses[1].value, 0.800001)
        XCTAssertEqual(try result.evaluate(result.optimum.settings), result.optimum)

        let fixed: [Cell] = [200, 1, 125, 95].map(Cell.number)
        let infeasible = try result.evaluate(fixed)
        XCTAssertEqual(infeasible.desirability, 0)
        XCTAssertEqual(infeasible.responses[0].value, 15.1372908102, accuracy: 1e-8)
        XCTAssertEqual(infeasible.responses[1].value, 4.5328652056, accuracy: 1e-8)
        project.runs.append(result.report(in: project.workbook.sheets[0]))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testOptimizeTwoCoupledTargetsInMinitabThermalEnergyExample() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_RESPONSE_OPTIMIZER_SAMPLES"] else {
            throw XCTSkip("MINITAB_RESPONSE_OPTIMIZER_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("ThermalEnergyTest.MWX")
        let project = try WorkbookReading.openProject(source)
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let predictors = Array(sheet.columns[2...4])
        let models = project.runs.compactMap(\.storedLinearRegression)
        let insolation = try XCTUnwrap(models.first { $0.response == "Insolation" })
        let heatFlux = try XCTUnwrap(models.first { $0.response == "Heat Flux" })
        let targets: [ResponseOptimizer.Target] = [
            .init(model: insolation, goal: .target, lower: 568.55, target: 750, upper: 909.45),
            .init(model: heatFlux, goal: .target, lower: 181.50, target: 200, upper: 278.70)
        ]
        let factors = try predictors.map { column in
            let values = column.values.compactMap(\.number)
            return try ResponseOptimizer.Factor(id: column.id, name: column.name,
                                                domain: .range(XCTUnwrap(values.min()), XCTUnwrap(values.max())))
        }
        let result = try ResponseOptimizer.optimize(targets: targets, factors: factors)
        XCTAssertEqual(result.optimum.desirability, 1, accuracy: 1e-7)
        XCTAssertEqual(result.optimum.responses[0].value, 750, accuracy: 1e-4)
        XCTAssertEqual(result.optimum.responses[1].value, 200, accuracy: 1e-4)
        let published = try result.evaluate([32.2129, 34.9758, 18.3831].map(Cell.number))
        XCTAssertEqual(try XCTUnwrap(published.responses[0].interval).predictionUpper, 878.2, accuracy: 0.08)
        XCTAssertEqual(try XCTUnwrap(published.responses[1].interval).predictionUpper, 220.63, accuracy: 0.012)
    }

    func testExportSavedResponseSurfaceModelsAcrossWorksheetPaths() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES"] else {
            throw XCTSkip("MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: folder).appendingPathComponent("SealStrength_model.MWX")
        let original = try WorkbookReading.openProject(source)
        var project = try SigmaProject.decode(original.encode())
        let sheet = project.workbook.sheets[0]
        XCTAssertTrue(project.runs.allSatisfy { $0.minitabResponseSurfaceRecord != nil })
        let single = try reopen(MinitabWorksheetWriting.encode(sheet, runs: project.runs), suffix: "mwx")
        XCTAssertEqual(single.runs.map(\.minitabResponseSurfaceRecord), project.runs.map(\.minitabResponseSurfaceRecord))
        XCTAssertEqual(single.runs.map(\.storedResponseSurface), project.runs.map(\.storedResponseSurface))

        let other = try project.workbook.addSheet(name: "Первый лист")
        XCTAssertNotEqual(other, sheet.id)
        project.workbook.sheets.swapAt(0, 1)
        let multiple = try reopen(MinitabProjectWriting.encode(project), suffix: "mpx")
        let models = multiple.runs.filter { $0.storedResponseSurface != nil }
        XCTAssertEqual(models.map(\.worksheetID), [1, 1])
        XCTAssertEqual(models.map(\.minitabResponseSurfaceRecord), original.runs.map(\.minitabResponseSurfaceRecord))
        XCTAssertFalse(multiple.workbook.unhandled.contains { $0.contains("модели без импорта") })

        project.workbook.sheets[1].dataRevision = UUID()
        let old = try reopen(MinitabProjectWriting.encode(project), suffix: "mpx")
        XCTAssertTrue(old.runs.allSatisfy { $0.storedResponseSurface == nil })
    }

    func testResponseSurfacePlansSurviveMinitabExport() throws {
        let input = Workbook(name: "Планы поверхности отклика", sheets: [
            .init(id: 0, name: "Исходные данные", rowCount: 0, columns: [])
        ])
        let created = try SessionCommands.execute("""
        BBDESIGN 3 2;
          CNUM 3 2;
          CLEVEL "Z" "A" "B" 10 20;
          DESIGN.
        CCDESIGN 3;
          BLOCKS 2;
          DESIGN.
        """, workbook: input, sheetID: 0)
        XCTAssertNil(created.issue)
        var sheets = created.workbook.sheets
        let categories = try XCTUnwrap(sheets.first?.responseSurfacePlan?.categorical)
        XCTAssertEqual(categories, ["C8", "C9"])
        XCTAssertEqual(sheets.first?.responseSurfacePlan?.columns.levels["C8"], ["Z", "A", "B"].map(Cell.text))
        XCTAssertEqual(sheets.first?.responseSurfacePlan?.columns.levels["C9"], [10, 20].map(Cell.number))
        if let folder = ProcessInfo.processInfo.environment["MINITAB_RESPONSE_SURFACE_SAMPLES"] {
            let source = URL(fileURLWithPath: folder).appendingPathComponent("SealStrength.MWX")
            sheets.append(try XCTUnwrap(WorkbookReading.read(source).sheets.first))
        }
        if let folder = ProcessInfo.processInfo.environment["MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES"] {
            let source = URL(fileURLWithPath: folder).appendingPathComponent("TraySeal.MWX")
            let tray = try XCTUnwrap(WorkbookReading.read(source).sheets.first)
            XCTAssertEqual(tray.responseSurfacePlan?.kind, .boxBehnken)
            XCTAssertNil(tray.responseSurfacePlan?.alpha)
            sheets.append(tray)
        }
        if let folder = ProcessInfo.processInfo.environment["MINITAB_LEGACY_DOE_SAMPLES"] {
            for name in ["Cereal.MTW", "CapLiner.MTW"] {
                let source = URL(fileURLWithPath: folder).appendingPathComponent(name)
                let sheet = try XCTUnwrap(WorkbookReading.read(source).sheets.first)
                if name == "CapLiner.MTW" {
                    XCTAssertEqual(sheet.responseSurfacePlan?.categorical, ["C8"])
                    XCTAssertEqual(sheet.responseSurfacePlan?.columns.levels["C8"], [.text("Current"), .text("New")])
                }
                sheets.append(sheet)
            }
        }
        for index in sheets.indices {
            let sheet = sheets[index]
            let plan = try XCTUnwrap(sheet.responseSurfacePlan, sheet.name)
            let source = try MinitabWorksheetWriting.encode(sheet)
            let book = try WorkbookReading.readMinitab(source, isProject: false)
            let restored = try XCTUnwrap(book.sheets.first)
            XCTAssertEqual(restored.responseSurfacePlan, plan, sheet.name)
            XCTAssertEqual(restored.columns.map(\.values), sheet.columns.map(\.values), sheet.name)
            XCTAssertTrue(book.unhandled.isEmpty, sheet.name)
            sheets[index].id = index
        }
        let project = SigmaProject(workbook: Workbook(name: "DOE exchange", sheets: sheets))
        let restored = try WorkbookReading.readMinitab(MinitabProjectWriting.encode(project), isProject: true)
        XCTAssertEqual(restored.sheets.map(\.responseSurfacePlan), sheets.map(\.responseSurfacePlan))
        XCTAssertTrue(restored.unhandled.isEmpty)
    }

    func testSessionBriefKeepsResponseSurfaceStorageAndControlsMatrix() throws {
        let input = Workbook(name: "DOE", sheets: [.init(id: 0, name: "Empty", rowCount: 0, columns: [])])
        let alpha = sqrt(8.0 / 3)
        let tables = [expectedBoxBehnkenTable(), expectedCentralCompositeTable(alpha: alpha)]
        let titles = ["План Бокса — Бенкена", "Центральный композиционный план"]
        let names = ["StdOrder", "RunOrder", "PtType", "Blocks", "A", "B", "C"]
        for level in 0...3 {
            let result = try SessionCommands.execute("""
            BRIEF \(level).
            NOTE test
            BBDESIGN 3;
              DESIGN.
            WRITE 10 20 30.
            CCDESIGN 3;
              BLOCKS 2;
              DESIGN.
            """, workbook: input, sheetID: 0)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.reports.compactMap(\.minitabOutputText), [["test"], ["10\t20\t30"]])
            XCTAssertEqual(result.workbook.sheets.map(\.rowCount), [15, 20])
            XCTAssertEqual(result.workbook.sheets.map { $0.responseSurfacePlan?.kind }, [.boxBehnken, .centralComposite])
            for (sheet, table) in zip(result.workbook.sheets, tables) {
                XCTAssertEqual(sheet.columns.map(\.name), names)
                assertTableValues(sheet.columns, equal: table)
            }
            let reports = result.reports.filter { $0.minitabOutputText == nil }
            XCTAssertEqual(reports.map(\.title), level == 0 ? [] : titles)
            for (index, report) in zip(0..<2, reports) {
                let design = try XCTUnwrap(report.generalFactorialDesign)
                XCTAssertEqual(design.showMatrix, level == 3)
                XCTAssertNil(design.matrix)
                XCTAssertEqual(report.inputs, ["A", "B", "C"])
                let expected: [Double] = index == 0 ? [3, 15, 15, 1, 1, 3] : [3, 20, 20, 1, 2, 6, alpha, 6]
                XCTAssertEqual(report.metrics.count, expected.count)
                for (metric, value) in zip(report.metrics, expected) {
                    XCTAssertEqual(metric.value, value, accuracy: 1e-12, metric.name)
                }
            }
            let preview = try SessionCommands.execute("BBDESIGN 3.\nCCDESIGN 3;\nBLOCKS 2.",
                                                      workbook: input, sheetID: 0, precedingHistory: result.history)
            XCTAssertNil(preview.issue)
            XCTAssertEqual(preview.workbook, input)
            XCTAssertEqual(preview.reports.map(\.title), level == 0 ? [] : titles)
            for (report, table) in zip(preview.reports, tables) {
                let design = try XCTUnwrap(report.generalFactorialDesign)
                if level == 3 { assertTableValues(try XCTUnwrap(design.matrix), equal: table) }
                else { XCTAssertNil(design.matrix) }
            }
        }
    }

    func testLocalBriefOnlyOverridesOneDesign() throws {
        let input = Workbook(name: "DOE", sheets: [.init(id: 0, name: "Empty", rowCount: 0, columns: [])])
        for (global, local) in [(0, 2), (2, 0)] {
            let result = try SessionCommands.execute("""
            BRIEF \(global).
            BBDESIGN 3;
              BRIEF \(local);
              DESIGN.
            CCDESIGN 3;
              BLOCKS 2;
              DESIGN.
            """, workbook: input, sheetID: 0)
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.workbook.sheets.map(\.rowCount), [15, 20])
            XCTAssertEqual(result.reports.map(\.title), [global == 0 ? "План Бокса — Бенкена" : "Центральный композиционный план"])
        }
    }

    private func expectedBoxBehnkenTable() -> [[Double]] {
        let a: [Double] = [-1, 1, -1, 1, -1, 1, -1, 1, 0, 0, 0, 0, 0, 0, 0]
        let b: [Double] = [-1, -1, 1, 1, 0, 0, 0, 0, -1, 1, -1, 1, 0, 0, 0]
        let c: [Double] = [0, 0, 0, 0, -1, -1, 1, 1, -1, -1, 1, 1, 0, 0, 0]
        return [
            (1...15).map { Double($0) },
            (1...15).map { Double($0) },
            Array(repeating: 2.0, count: 12) + Array(repeating: 0.0, count: 3),
            Array(repeating: 1.0, count: 15),
            a, b, c
        ]
    }

    private func expectedCentralCompositeTable(alpha: Double) -> [[Double]] {
        let a: [Double] = [
            -1, 1, -1, 1, -1, 1, -1, 1,
            0, 0, 0, 0,
            -alpha, alpha, 0, 0, 0, 0,
            0, 0
        ]
        let b: [Double] = [
            -1, -1, 1, 1, -1, -1, 1, 1,
            0, 0, 0, 0,
            0, 0, -alpha, alpha, 0, 0,
            0, 0
        ]
        let c: [Double] = [
            -1, -1, -1, -1, 1, 1, 1, 1,
            0, 0, 0, 0,
            0, 0, 0, 0, -alpha, alpha,
            0, 0
        ]
        return [
            (1...20).map { Double($0) },
            (1...20).map { Double($0) },
            Array(repeating: 1.0, count: 8) + Array(repeating: 0.0, count: 4)
                + Array(repeating: -1.0, count: 6) + Array(repeating: 0.0, count: 2),
            Array(repeating: 1.0, count: 12) + Array(repeating: 2.0, count: 8),
            a, b, c
        ]
    }

    private func assertTableValues(_ columns: [Column], equal expected: [[Double]]) {
        XCTAssertEqual(columns.count, expected.count)
        for (column, values) in zip(columns, expected) {
            let actual = column.values.map { $0.number ?? .nan }
            XCTAssertEqual(actual.count, values.count, column.name)
            for (value, reference) in zip(actual, values) {
                XCTAssertEqual(value, reference, accuracy: 1e-12, column.name)
            }
        }
    }

    func testDesignCommandsAndBlockedCatalogue() throws {
        let result = try SessionCommands.execute("""
        BBDESIGN 3 1;
          CNUM 2;
          CLEVEL "North" "South";
          LEVELS 0 2 0 3 0 1;
          REPS 2;
          RBLOCK;
          DESIGN;
          NAMES "CSyrup" "Sugar" "ArtSweet" "Site";
          BRIEF 3.
        CCDESIGN 3;
          BLOCKS 2;
          DESIGN.
        """, workbook: Workbook(name: "DOE", sheets: [.init(id: 0, name: "Empty", rowCount: 0, columns: [])]), sheetID: 0)
        XCTAssertNil(result.issue)
        let sheets = result.workbook.sheets
        XCTAssertEqual(sheets.map(\.rowCount), [60, 20])
        XCTAssertEqual(sheets.first?.responseSurfacePlan?.kind, .boxBehnken)
        XCTAssertEqual(sheets.first?.responseSurfacePlan?.categorical, ["C8"])
        XCTAssertEqual(sheets.first?.columns[4].values.prefix(4).map(\.number), [0, 2, 0, 2])
        let central = try XCTUnwrap(sheets.last)
        let alpha = try XCTUnwrap(central.responseSurfacePlan?.alpha)
        XCTAssertEqual(alpha, sqrt(8.0 / 3), accuracy: 1e-12)
        XCTAssertEqual(central.columns[2].sampleNumbers, Array(repeating: 1, count: 8) + Array(repeating: 0, count: 4)
                       + Array(repeating: -1, count: 6) + Array(repeating: 0, count: 2))
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)

        let counts = [3: 15, 4: 27, 5: 46, 6: 54, 7: 62, 9: 130, 10: 170]
        for (count, expected) in counts {
            let factors = TwoLevelFactorial.letters.prefix(count).map { TwoLevelFactorial.Factor($0) }
            for blockCount in ResponseSurfaceDesign.blockChoices(kind: .boxBehnken, count: count) {
                var options = ResponseSurfaceDesign.Options(kind: .boxBehnken, factors: factors)
                options.blocks = blockCount
                let plan = try ResponseSurfaceDesign.make(options)
                XCTAssertEqual(plan.baseRuns, expected)
                let blocks = plan.columns[3].sampleNumbers
                for column in plan.columns.dropFirst(4) {
                    let values = column.sampleNumbers.compactMap { $0 }
                    let meanSquare = values.map { $0 * $0 }.reduce(0, +) / Double(expected)
                    for block in 1...blockCount {
                        let selected = zip(blocks, values).filter { $0.0 == Double(block) }.map(\.1)
                        XCTAssertEqual(selected.count, expected / blockCount)
                        XCTAssertEqual(selected.reduce(0, +), 0)
                        XCTAssertEqual(selected.map { $0 * $0 }.reduce(0, +) / Double(selected.count), meanSquare)
                    }
                }
            }
        }
        let composite = [2: [1: 14], 3: [1: 20], 4: [1: 30], 5: [1: 54, 2: 33], 6: [1: 90, 2: 54],
                         7: [1: 160, 2: 90], 8: [2: 160, 4: 90], 9: [4: 160], 10: [8: 160]]
        for (count, fractions) in composite {
            let factors = TwoLevelFactorial.letters.prefix(count).map { TwoLevelFactorial.Factor($0) }
            for (fraction, expected) in fractions {
                for blockCount in ResponseSurfaceDesign.blockChoices(kind: .centralComposite, count: count, fraction: fraction) where blockCount > 1 {
                    var options = ResponseSurfaceDesign.Options(kind: .centralComposite, factors: factors)
                    options.blocks = blockCount
                    options.fraction = fraction
                    XCTAssertEqual(try ResponseSurfaceDesign.make(options).baseRuns, expected)
                }
            }
        }
    }

    func testOfficialSealStrengthQuadraticModel() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_RESPONSE_SURFACE_SAMPLES"] else {
            throw XCTSkip("MINITAB_RESPONSE_SURFACE_SAMPLES is not set")
        }
        let source = URL(fileURLWithPath: directory).appendingPathComponent("SealStrength.MWX")
        let project = try WorkbookReading.openProject(source)
        let book = project.workbook
        let sheet = try XCTUnwrap(book.sheets.first)
        let plan = try XCTUnwrap(sheet.responseSurfacePlan)
        XCTAssertEqual(plan.kind, .centralComposite)
        XCTAssertEqual(plan.alpha, 2)
        XCTAssertEqual(plan.columns.factors, ["C5", "C6", "C7", "C8"])
        XCTAssertEqual(plan.columns.levels["C5"], [.number(150), .number(200)])
        let factors = try plan.columns.factors.map { id -> TwoLevelFactorial.Factor in
            let name = try XCTUnwrap(sheet.columns.first { $0.id == id }?.name)
            let levels = try XCTUnwrap(plan.columns.levels[id])
            return .init(name, low: levels[0], high: levels[1])
        }
        let generated = try ResponseSurfaceDesign.make(.init(kind: .centralComposite, factors: factors))
        let standard = sheet.columns[0].sampleNumbers.enumerated().sorted { ($0.element ?? 0) < ($1.element ?? 0) }.map(\.offset)
        for index in 2..<8 {
            let expected = standard.compactMap { sheet.columns[index].values[$0].number }
            let actual = generated.columns[index].sampleNumbers.compactMap { $0 }
            XCTAssertEqual(actual.count, expected.count)
            for (value, reference) in zip(actual, expected) {
                XCTAssertEqual(value, reference, accuracy: 1e-10, generated.columns[index].name)
            }
        }
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let command = """
        RSREG;
          RESPONSE C9;
          FACTOR C5-C8;
          INUNIT 1;
          FITS C11.
        """
        let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        let fit = try XCTUnwrap(output.reports.first?.regression)
        XCTAssertEqual(fit.s, 4.40228, accuracy: 0.00001)
        XCTAssertEqual(fit.rSquared, 0.7858, accuracy: 0.0001)
        XCTAssertEqual(fit.errorDF, 16)
        let coefficient = try XCTUnwrap(fit.coefficients.first { $0.term == "HotBarT × DwelTime" })
        XCTAssertEqual(coefficient.estimate, -5.81, accuracy: 0.006)
        let measured = sheet.columns[4..<8].map { $0.values[2] }
        XCTAssertEqual(try fit.model.predict(measured).value, 14.4258333333, accuracy: 1e-8)
        for (name, expected) in [("Линейные члены", 218.65), ("Квадратичные члены", 372.07),
                                 ("Парные взаимодействия", 546.79)] {
            let row = try XCTUnwrap(fit.anova.first { $0.source == name })
            XCTAssertEqual(row.sumSquares, expected, accuracy: 0.006)
        }
        let storage = try XCTUnwrap(output.worksheet.columns.first { $0.id == "C11" })
        XCTAssertEqual(storage.sampleNumbers.compactMap { $0 }.count, 31)
        XCTAssertEqual(try XCTUnwrap(storage.values[2].number), 14.43, accuracy: 0.01)
        let saved = SigmaProject(workbook: output.workbook, runs: output.reports)
        let reopened = try SigmaProject.decode(saved.encode())
        XCTAssertEqual(reopened, saved)
        XCTAssertFalse(reopened.isOutdated(try XCTUnwrap(reopened.runs.first)))
        let native = try reopen(MinitabWorksheetWriting.encode(sheet, runs: output.reports), suffix: "mwx")
        let model = try XCTUnwrap(native.runs.first?.storedResponseSurface)
        let expected = try fit.model.predict(measured)
        let actual = try model.predict(measured)
        XCTAssertEqual(actual.value, expected.value, accuracy: 1e-10)
        XCTAssertEqual(actual.standardError, expected.standardError, accuracy: 1e-10)
        XCTAssertEqual(actual.meanLower, expected.meanLower, accuracy: 1e-10)
        XCTAssertEqual(actual.predictionUpper, expected.predictionUpper, accuracy: 1e-10)
    }

    private func reopen(_ data: Data, suffix: String) throws -> SigmaProject {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + suffix)
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)
        return try WorkbookReading.openProject(url)
    }
}
