import XCTest
@testable import SigmaCore

final class FactorialAnalysisTests: XCTestCase {
    func testSessionFitsFactorialEffectsAndStoresModelColumns() throws {
        let a: [Double] = [-1, 1, -1, 1, -1, 1, -1, 1]
        let b: [Double] = [-1, -1, 1, 1, -1, -1, 1, 1]
        let y = a.indices.map { i -> Double in
            let model = 10 + 3 * a[i] - 2 * b[i] + 4 * a[i] * b[i]
            return model + (i < 4 ? -1 : 1)
        }
        var workbook = Workbook(name: "DOE", sheets: [])
        let id = try workbook.addSheet(name: "Design", columns: [a, b, y].enumerated().map { i, values in
            Column(id: "C\(i + 1)", name: ["A", "B", "Y"][i], kind: .numeric, values: values.map(Cell.number))
        })
        let result = try SessionCommands.execute("""
            FFACTORIAL;
              RESPONSE C3;
              FACTOR C1 C2;
              TERMS C1 C2 C1*C2;
              GPARETO;
              EFFECTS C4;
              COEFFICIENTS C5;
              FITS C6;
              XMATRIX M1.
            """, workbook: workbook, sheetID: id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 1)
        let columns = result.worksheet.columns
        let effects = try XCTUnwrap(columns.first { $0.id == "C4" }).sampleNumbers.compactMap { $0 }
        XCTAssertEqual(effects.count, 3)
        for (actual, expected) in zip(effects, [6.0, -4, 8]) { XCTAssertEqual(actual, expected, accuracy: 1e-10) }
        XCTAssertEqual(columns.first { $0.id == "C5" }?.sampleNumbers.count, 4)
        XCTAssertEqual(columns.first { $0.id == "C6" }?.sampleNumbers.count, 8)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        XCTAssertEqual(result.worksheet.storedMatrixIDs, [1])
        XCTAssertEqual(try result.worksheet.matrixColumns(1).count, 4)
        XCTAssertFalse(project.isOutdated(try XCTUnwrap(project.runs.first)))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let archived = try XCTUnwrap(restored.runs.first { $0.factorialAnalysis != nil })
        XCTAssertEqual(archived.factorialAnalysis, result.reports.first?.factorialAnalysis)
        XCTAssertEqual(archived.minitabCommandLines, result.reports.first?.minitabCommandLines)
        XCTAssertNotNil(archived.minitabTables?.first { $0.title == "Коэффициенты и эффекты" })
    }

    func testFactorialPlotsUseCurrentModelAndRecoverFromMPX() throws {
        let a: [Double] = [-1, 1, -1, 1, -1, 1, -1, 1]
        let b: [Double] = [-1, -1, 1, 1, -1, -1, 1, 1]
        let y = a.indices.map { 10 + 3 * a[$0] - 2 * b[$0] + 4 * a[$0] * b[$0] + ($0 < 4 ? -1 : 1) }
        let input = [a, b, y].enumerated().map { index, values in
            Column(id: "C\(index + 1)", name: ["A", "B", "Y"][index], kind: .numeric, values: values.map(Cell.number))
        }
        let sheet = Worksheet(id: 1, name: "Design", rowCount: 8, columns: input)
        let result = try SessionCommands.execute("""
            FFACTORIAL;
              RESPONSE C3;
              FACTOR C1 C2;
              TERMS C1 C2 C1*C2.
            FACPLOT C3;
              FACTORS C1 C2;
              GMAIN;
              GINT;
              LOWER;
              GMODEL.
            """, workbook: Workbook(name: "DOE", sheets: [sheet]), sheetID: 1)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 2)
        let tables = try XCTUnwrap(result.reports.last?.minitabTables)
        XCTAssertEqual(tables.count, 3)
        for (actual, expected) in zip(tables.last?.rows.compactMap { $0.last?.number } ?? [], [13.0, 11, 1, 15]) {
            XCTAssertEqual(actual, expected, accuracy: 1e-10)
        }
        XCTAssertEqual(tables.last?.rows.count, 4)
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: archive) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: result.workbook, runs: result.reports)).write(to: archive)
        let restored = try WorkbookReading.openProject(archive)
        XCTAssertEqual(restored.runs.last?.minitabTables, tables)
    }

    func testOriginalLegacyFactorialWorksheetsAndProjectRestoreDesignRoles() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_LEGACY_DOE_SAMPLES"] else {
            throw XCTSkip("MINITAB_LEGACY_DOE_SAMPLES is not set")
        }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        let primer = try WorkbookReading.openProject(directory.appendingPathComponent("PrimerComplete.MTW"))
        let sheet = try XCTUnwrap(primer.workbook.sheets.first)
        let layout = try XCTUnwrap(sheet.factorialLayout)
        XCTAssertEqual(layout.factors, ["C5", "C6"])
        XCTAssertEqual(layout.block, "C4")
        XCTAssertEqual(layout.center, "C3")
        XCTAssertEqual(layout.runOrder, "C2")
        XCTAssertFalse(layout.coded)
        XCTAssertEqual(layout.levels["C5"], [.number(310), .number(380)])
        XCTAssertEqual(layout.levels["C6"], [.text("One"), .text("Two")])
        XCTAssertEqual(try SigmaProject.decode(primer.encode()), primer)
        var options = FactorialAnalysis.Options()
        options.coded = layout.coded
        options.levels = layout.levels
        options.terms = try FactorialAnalysis.factorialTerms(layout.factors, through: 2)
        let fit = try FactorialAnalysis.fit(response: sheet.columns[6], factors: Array(sheet.columns[4...5]),
                                            order: sheet.columns[1], options: options).result
        XCTAssertEqual(fit.effects.count, 3)
        for (actual, expected) in zip(fit.effects.map(\.value), [-0.13375, 0.47375, -0.06125]) {
            XCTAssertEqual(actual, expected, accuracy: 1e-10)
        }
        XCTAssertEqual(fit.fit.s, 0.11677078687183129, accuracy: 1e-12)


        let project = try WorkbookReading.openProject(directory.appendingPathComponent("SprayDryComplete.MPJ"))
        let spray = try XCTUnwrap(project.workbook.sheets.first)
        XCTAssertEqual(spray.factorialLayout?.factors, ["C5", "C6", "C7", "C8"])
        XCTAssertEqual(spray.factorialLayout?.levels["C6"], [.text("Two-Fluid"), .text("Rotary")])

        let impurity = try WorkbookReading.read(directory.appendingPathComponent("ImpurityFactorial.MTW"))
        let general = try XCTUnwrap(impurity.sheets.first?.factorialLayout)
        XCTAssertEqual(general.isGeneralFull, true)
        XCTAssertEqual(general.levels["C5"], ["AX-12", "RL-14", "PE-01"].map(Cell.text))
        XCTAssertEqual(general.levels["C6"], ["C-12", "C-41", "C-53", "C-79"].map(Cell.text))

        let surface = try WorkbookReading.read(directory.appendingPathComponent("Cereal.MTW"))
        XCTAssertNil(surface.sheets.first?.factorialLayout)
        XCTAssertEqual(surface.sheets.first?.responseSurfacePlan?.kind, .boxBehnken)
        XCTAssertEqual(surface.sheets.first?.responseSurfacePlan?.columns.factors, ["C5", "C6", "C7"])
    }

    func testMinitabExportsImportedAndCreatedFactorialDesigns() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_LEGACY_DOE_SAMPLES"] else {
            throw XCTSkip("MINITAB_LEGACY_DOE_SAMPLES is not set")
        }
        let directory = URL(fileURLWithPath: folder, isDirectory: true)
        var book = Workbook(name: "Созданный план", sheets: [])
        let initial = try book.addSheet(name: "Исходный лист")
        let plan = try GeneralFactorialDesign.make(.init(factors: [
            .init("Скорость", levels: [0.125, 0.5, 1.75].map(Cell.number)),
            .init("Настройка", levels: [.text("Z"), .text("A \"B\"")])
        ]))
        let created = try plan.store(in: &book, worksheetID: initial)
        let twoLevel = try TwoLevelFactorial.make(.init(factors: [
            .init("Температура", low: .number(10), high: .number(20)),
            .init("Категория", low: .text("Z"), high: .text("A"))
        ]))
        let twoLevelID = try twoLevel.store(in: &book, worksheetID: initial)
        var sheets = try [created, twoLevelID].map { id in
            try XCTUnwrap(book.sheets.first { $0.id == id })
        }
        if let official = ProcessInfo.processInfo.environment["MINITAB_FACTORIAL_SAMPLES"] {
            let url = URL(fileURLWithPath: official).appendingPathComponent("InsulationProperties.MWX")
            sheets.append(try XCTUnwrap(WorkbookReading.read(url).sheets.first))
        }
        for name in ["PrimerComplete.MTW", "ImpurityFactorial.MTW"] {
            let input = try WorkbookReading.read(directory.appendingPathComponent(name))
            sheets.append(try XCTUnwrap(input.sheets.first))
        }
        for source in sheets {
            let layout = try XCTUnwrap(source.factorialLayout)
            let data = try MinitabWorksheetWriting.encode(source)
            let workbook = try WorkbookReading.readMinitab(data, isProject: false)
            let opened = try XCTUnwrap(workbook.sheets.first)
            XCTAssertEqual(opened.factorialLayout, layout, source.name)
            XCTAssertEqual(opened.columns.map(\.values), source.columns.map(\.values))
            XCTAssertTrue(workbook.unhandled.isEmpty, source.name)
        }
        for index in sheets.indices { sheets[index].id = index }
        let project = SigmaProject(workbook: Workbook(name: "Экспорт DOE", sheets: sheets))
        let reopened = try WorkbookReading.readMinitab(MinitabProjectWriting.encode(project), isProject: true)
        XCTAssertEqual(reopened.sheets.map(\.factorialLayout), sheets.map(\.factorialLayout))
        XCTAssertTrue(reopened.unhandled.isEmpty)
    }

    func testStoredFactorialModelsKeepCodingAndPredictionThroughBothFormats() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_STORED_FACTORIAL_SAMPLES"] else {
            throw XCTSkip("MINITAB_STORED_FACTORIAL_SAMPLES is not set")
        }
        let path = URL(fileURLWithPath: directory).appendingPathComponent("InsulationProperties_model.MWX")
        let original = try WorkbookReading.openProject(path)
        let sheet = try XCTUnwrap(original.workbook.sheets.first)
        let models = original.runs.compactMap(\.storedFactorialRegression)
        XCTAssertEqual(models.map(\.response), ["Insulation", "Density", "Strength"])
        let point: [Cell] = [.text("Formula1"), .number(75), .number(85), .number(25), .number(21.4875)]
        for (model, expected) in zip(models, [13.4348768789163, 1.1287357259382, 23.2470311560824]) {
            XCTAssertEqual(try model.predict(point).value, expected, accuracy: 1e-9)
        }
        let fit = try SessionCommands.execute("""
            FFACTORIAL;
              RESPONSE C12;
              FACTOR C5-C8;
              COVARIATES C9;
              TERMS C9 C5 C6 C7 C8 C5*C6 C5*C7 C5*C8 C6*C7 C6*C8 C7*C8.
            """, workbook: original.workbook, sheetID: sheet.id)
        XCTAssertNil(fit.issue)
        let modeled = SigmaProject(workbook: fit.workbook, runs: fit.reports)
        let model = try XCTUnwrap(modeled.runs.first?.factorialPredictionModel)
        XCTAssertEqual(try model.predict(point).value, 23.2470311560824, accuracy: 1e-9)

        for project in [try SigmaProject.decode(original.encode()), modeled] {
            let projectSheet = try XCTUnwrap(project.workbook.sheets.first)
            let files = [(try MinitabWorksheetWriting.encode(projectSheet, runs: project.runs), "mwx"),
                         (try MinitabProjectWriting.encode(project), "mpx")]
            for (bytes, suffix) in files {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix)
                defer { try? FileManager.default.removeItem(at: url) }
                try bytes.write(to: url)
                let reopened = try WorkbookReading.openProject(url)
                let current = try XCTUnwrap(reopened.workbook.sheets.first)
                XCTAssertEqual(current.factorialLayout, projectSheet.factorialLayout)
                XCTAssertEqual(reopened.runs.compactMap(\.storedFactorialRegression).count, project.runs.count)
                if project.runs.first?.storedFactorialRegression != nil {
                    XCTAssertEqual(reopened.runs.compactMap(\.minitabLinearRegressionRecord),
                                   project.runs.compactMap(\.minitabLinearRegressionRecord))
                }
                let forecasts = try SessionCommands.execute("""
                    PREDICT C12;
                      KPREDICTORS 'Formula1' 75 85 25.
                    PREDICT C12;
                      KPREDICTORS 'Formula1' 75 85 25;
                      KCOVARIATES 22.5.
                    PREDICT C12;
                      CPREDICTORS C5 C6 C7 C8;
                      CCOVARIATES C9.
                    PREDICT C12;
                      CPREDICTORS C5 C6 C7 C8.
                    """, workbook: reopened.workbook, sheetID: current.id, availableModels: reopened.runs)
                XCTAssertNil(forecasts.issue)
                XCTAssertEqual(forecasts.reports.count, 4)
                let mean = try XCTUnwrap(forecasts.reports.first?.generalizedPrediction?.rows.first?.estimate)
                XCTAssertEqual(mean.fit, 23.2470311560824, accuracy: 1e-9)
                XCTAssertEqual(try XCTUnwrap(mean.lower), 19.7284506923109, accuracy: 1e-9)
                let adjusted = try XCTUnwrap(forecasts.reports[1].generalizedPrediction?.rows.first?.estimate)
                XCTAssertEqual(adjusted.fit, mean.fit - 1.2290598727129343 * (22.5 - 21.4875), accuracy: 1e-9)
                let scenario = Array(current.columns[4...8]).map { $0.values[0] }
                let model = try XCTUnwrap(reopened.runs.compactMap(\.storedFactorialRegression).last)
                let actual = try XCTUnwrap(forecasts.reports[2].generalizedPrediction?.rows.first?.estimate)
                XCTAssertEqual(actual.fit, try model.predict(scenario).value, accuracy: 1e-9)
                let atMean = try XCTUnwrap(forecasts.reports[3].generalizedPrediction?.rows.first?.estimate)
                XCTAssertEqual(atMean.fit, try model.predict(Array(scenario.dropLast()) + [.number(21.4875)]).value, accuracy: 1e-9)
            }
        }
    }

    func testPublishedDesignLayoutAndGroupedAdjustedSumsOfSquares() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_FACTORIAL_SAMPLES"] else {
            throw XCTSkip("MINITAB_FACTORIAL_SAMPLES is not set")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: directory).appendingPathComponent("InsulationProperties.MWX"))
        let sheet = project.workbook.sheets[0]
        let layout = try XCTUnwrap(sheet.factorialLayout)
        XCTAssertEqual(layout.factors, ["C5", "C6", "C7", "C8"])
        XCTAssertEqual(layout.levels["C5"], [.text("Formula1"), .text("Formula2")])
        let command = """
            FFACTORIAL;
              RESPONSE C12;
              FACTOR C5-C8;
              COVARIATES C9;
              TERMS C9 C5 C6 C7 C8 C5*C6 C5*C7 C5*C8 C6*C7 C6*C8 C7*C8;
              GPARETO;
              GFOURPACK C2;
              HI C14.
            """
        let run = try SessionCommands.execute(command, workbook: project.workbook, sheetID: sheet.id)
        XCTAssertNil(run.issue)
        let result = try XCTUnwrap(run.reports.first?.factorialAnalysis)
        XCTAssertEqual(result.effects.count, 10)
        XCTAssertEqual(result.fit.s, 1.51005, accuracy: 0.000005)
        XCTAssertEqual(result.fit.rSquared, 0.9802, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(result.margin), 2.7764451052, accuracy: 1e-8)
        let linear = try XCTUnwrap(result.anova.first { $0.source == "Линейные эффекты" })
        XCTAssertEqual(linear.df, 4)
        XCTAssertEqual(linear.sumSquares, 304.587, accuracy: 0.0005)
        let interactions = try XCTUnwrap(result.anova.first { $0.source == "Парные взаимодействия" })
        XCTAssertEqual(interactions.df, 6)
        XCTAssertEqual(interactions.sumSquares, 20.309, accuracy: 0.0005)
        let equation = try XCTUnwrap(result.uncodedEquation)
        XCTAssertEqual(try XCTUnwrap(equation.first).estimate, 52.7, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(equation.first { $0.name == "Material" }).estimate, 10.43, accuracy: 0.005)
    }

    func testSaturatedDesignUsesLenthThresholdWithoutFabricatingErrors() throws {
        let rows: [[Double]] = (0..<3).map { bit in (0..<8).map { $0 & (1 << bit) == 0 ? -1 : 1 } }
        let factors = rows.enumerated().map { Column(id: "C\($0 + 1)", name: ["A", "B", "C"][$0],
                                                     kind: .numeric, values: $1.map(Cell.number)) }
        let response = Column(id: "C4", name: "Y", kind: .numeric,
                              values: [14.75, 34.25, 10.25, 16.75, 23.25, 25.75, 7.75, 27.25].map(Cell.number))
        var options = FactorialAnalysis.Options()
        options.terms = try FactorialAnalysis.factorialTerms(factors.map(\.id), through: 3)
        let fit = try FactorialAnalysis.fit(response: response, factors: factors, options: options).result
        XCTAssertEqual(fit.fit.errorDF, 0)
        let pseudo = try XCTUnwrap(fit.pseudoSE)
        XCTAssertEqual(pseudo, 2.25, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(fit.margin), 8.4692769122, accuracy: 1e-8)
        XCTAssertTrue(fit.effects.allSatisfy { $0.statistic == nil })
        XCTAssertTrue(fit.fit.coefficients.allSatisfy { $0.p == nil })
        XCTAssertEqual(fit.effects.compactMap { abs($0.value) > (fit.margin ?? .infinity) ? $0.label : nil }, ["A", "B"])
    }

    func testRankDeficiencyKeepsFirstEstimableEffectAndCenterTestsCurvature() throws {
        let a: [Cell] = [-1, 1, -1, 1, 0, 0].map(Cell.number)
        let block = Column(id: "C7", name: "Ctr", kind: .numeric, values: [1, 1, 1, 1, 0, 0].map(Cell.number))
        let y = Column(id: "C4", name: "Y", kind: .numeric, values: [8, 12, 7, 13, 16, 17].map(Cell.number))
        let factors = ["A", "B"].enumerated().map {
            Column(id: "C\($0 + 1)", name: $1, kind: .numeric, values: a)
        }
        let result = try FactorialAnalysis.fit(response: y, factors: factors, center: block).result
        XCTAssertEqual(result.effects.map(\.term), ["A"])
        XCTAssertEqual(result.excludedTerms, ["B"])
        let curvature = try XCTUnwrap(result.anova.first { $0.source == "Кривизна" })
        XCTAssertEqual(curvature.df, 1)
        XCTAssertNotNil(curvature.p)
    }
}
