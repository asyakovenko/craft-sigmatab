import XCTest
@testable import SigmaCore

final class ResponseOptimizerTests: XCTestCase {
    func testScreeningOptimizerMatchesBoundaryAndJointTarget() throws {
        let original = try project("ultrasonic_cleaner_model.MWX", fixture: "MINITAB_DSD_SAMPLES")
        var book = original.workbook
        var sheet = try XCTUnwrap(book.sheets.first)
        let burst = try XCTUnwrap(sheet.columns.first { $0.id == "C7" })
        let center = try XCTUnwrap(sheet.columns.first { $0.id == "C9" })
        let values: [Cell] = try zip(burst.values, center.values).map { x, y in
            .number(0.4 * (try XCTUnwrap(x.number)) - 0.6 * (try XCTUnwrap(y.number)))
        }
        try sheet.storeNumericColumns([Column(id: "C13", name: "Guard", kind: .numeric, values: values)])
        try book.replaceSheet(sheet, preservingRevisionWhenAppending: true)
        let commands = """
        SCREEN;
          RESPONSE C13;
          TERMS C7 C9.
        MMOPT "definitive_screening_model|1";
          GOAL 3;
          MINACCEPT 580;
          MAXACCEPT 670;
          TARGET 670;
          HOLD 1 0.55;
          HOLD 3 5.5;
          HOLD 5 5.
        MMOPT C12 C13;
          GOAL 2 2;
          MINACCEPT 580 -3;
          MAXACCEPT 660 1;
          TARGET 622.3373743993011 -1.4;
          HOLD 1 0.55;
          HOLD 3 5.5;
          HOLD 5 5;
          START 0.55 2 5.5 3 5;
          DSTORE C14;
          DLEVELS 0.55 7 5.5 7 5.
        """
        let outcome = try SessionCommands.execute(commands, workbook: book, sheetID: sheet.id, availableModels: original.runs)
        XCTAssertNil(outcome.issue, outcome.issue ?? "")
        let solutions = outcome.reports.compactMap(\.responseOptimization)
        XCTAssertEqual(solutions.count, 2)
        let boundary = try XCTUnwrap(solutions.first?.optimum)
        XCTAssertEqual(boundary.settings, [0.55, 10, 5.5, 10, 5].map(Cell.number))
        XCTAssertEqual(try XCTUnwrap(boundary.responses.first?.value), 648.0193315858454, accuracy: 1e-9)
        let joint = try XCTUnwrap(solutions.last)
        XCTAssertEqual(joint.optimum.responses.map(\.name), ["Power", "Guard"])
        XCTAssertEqual(try XCTUnwrap(joint.optimum.settings[1].number), 7, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(joint.optimum.settings[3].number), 7, accuracy: 1e-5)
        XCTAssertEqual(joint.optimum.desirability, 1, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(outcome.worksheet.columns.first { $0.id == "C14" }?.values.first?.number), 1, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(joint.optimum.responses.first?.estimate?.fit), 622.3373743993011, accuracy: 1e-6)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(.init(workbook: outcome.workbook, runs: original.runs + outcome.reports)).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        let restored = try XCTUnwrap(reopened.runs.last?.responseOptimization)
        XCTAssertTrue(restored == joint)
        let profile = restored.profile(for: 1, at: restored.optimum.settings, measure: .fitted(0))
        XCTAssertEqual(profile.count, 41)
        XCTAssertTrue(profile.allSatisfy { $0.1 != nil })
    }

    func testBinaryScreeningOptimizerUsesProbabilityConstraints() throws {
        let fixture = "MINITAB_BINARY_DSD_SAMPLES"
        let source = try project("PretzelColor.MWX", fixture: fixture)
        let directory = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment[fixture]))
        let script = try String(contentsOf: directory.appending(path: "Pretzel-Color.mtb"), encoding: .utf8)
        let fitted = try execute(script, source: source)
        XCTAssertNil(fitted.issue, fitted.issue ?? "")
        let workbook = SigmaProject(workbook: fitted.workbook, runs: fitted.reports)
        let command = """
        MMOPT "definitive_screening_model|1";
          GOAL 3;
          TARGET 1;
          MAXACCEPT 1;
          HOLD 1 3;
          HOLD 2 142;
          MINACCEPT
        """
        let result = try execute(command + " 0.", source: workbook)
        XCTAssertNil(result.issue, result.issue ?? "")
        let optimum = try XCTUnwrap(result.reports.last?.responseOptimization?.optimum)
        XCTAssertEqual(try XCTUnwrap(optimum.responses.first?.value), 0.9163332418086206, accuracy: 1e-9)
        XCTAssertNotNil(optimum.responses.first?.estimate?.lower)
        XCTAssertNotNil(try execute(command + " -0.1.", source: workbook).issue)
    }

    func testOptimizerUsesNaturalDomainsForCodedScreeningAndFixesCovariate() throws {
        let source = try project("ultrasonic_cleaner.MWX", fixture: "MINITAB_DSD_SAMPLES")
        var book = source.workbook
        var sheet = try XCTUnwrap(book.sheets.first)
        var plan = try XCTUnwrap(sheet.responseSurfacePlan)
        let layout = plan.columns
        for id in layout.factors {
            let index = try XCTUnwrap(sheet.columns.firstIndex { $0.id == id })
            let levels = try XCTUnwrap(layout.levels[id])
            let low = try XCTUnwrap(levels.first?.number), high = try XCTUnwrap(levels.last?.number)
            let scale = try XCTUnwrap(LinearRegressionModel.InputCoding(low: low, high: high))
            sheet.columns[index].values = try sheet.columns[index].values.map { try scale.encode($0) }
        }
        plan.columns = .init(factors: layout.factors, block: layout.block, center: layout.center,
                             runOrder: layout.runOrder, coded: true, levels: layout.levels,
                             standardOrder: layout.standardOrder)
        sheet.responseSurfacePlan = plan
        let values = (0..<sheet.rowCount).map { Cell.number(20 + Double($0) * 0.25) }
        try sheet.storeNumericColumns([Column(id: "C13", name: "Temperature", kind: .numeric, values: values)])
        try book.replaceSheet(sheet)
        let result = try SessionCommands.execute("""
        SCREEN;
          RESPONSE C12;
          COVARIATES C13;
          TERMS C7 C9 C13 C7*C9;
          INUNIT 0.
        MMOPT C12;
          GOAL 3;
          MINACCEPT 400;
          MAXACCEPT 800;
          TARGET 800.
        """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue, result.issue ?? "")
        let optimizer = try XCTUnwrap(result.reports.last?.responseOptimization)
        let domains = Dictionary(uniqueKeysWithValues: optimizer.factors.map { ($0.id, $0.domain) })
        XCTAssertEqual(domains["C7"], .range(1, 10))
        XCTAssertEqual(domains["C9"], .range(0, 10))
        XCTAssertEqual(domains["C13"], .range(22, 22))
    }

    func testMixtureJointOptimumAndStorePreserveDesign() throws {
        guard let directory = ProcessInfo.processInfo.environment["MINITAB_MIXTURE_SAMPLES"] else {
            throw XCTSkip("MINITAB_MIXTURE_SAMPLES is not set")
        }
        let url = URL(fileURLWithPath: directory).appendingPathComponent("FondueRecipe.MWX")
        let workbook = try WorkbookReading.read(url)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let fits = (9...11).map { response in
            """
            MIXREG C\(response) = C5 C6 C7 C5*C6 C6*C7 C5*C8 C6*C8 C7*C8;
              PROC C8;
              INUNIT 1;
              DESIGN.
            """
        }.joined(separator: "\n")
        let result = try SessionCommands.execute(fits + "\n" + """
            MROPT C9-C11;
              GOAL 3 2 1;
              MINACCEPT 60 1.5 0.5;
              MAXACCEPT 100 3 1.5;
              TARGET 100 2 0.5;
              IMPORTANCE 2 1 1;
              DSTORE C12;
              OPTIPLOT.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.last)
        let optimization = try XCTUnwrap(report.responseOptimization)
        let best = optimization.optimum
        XCTAssertEqual(best.settings.compactMap(\.number).count, 4)
        for (value, expected) in zip(best.settings.compactMap(\.number), [0.3, 0.3, 0.4, 82.2249863184]) {
            XCTAssertEqual(value, expected, accuracy: 2e-5)
        }
        XCTAssertEqual(best.desirability, 0.68559881938, accuracy: 1e-7)
        let saved = try XCTUnwrap(result.workbook.sheets.first?.columns.last)
        XCTAssertEqual(saved.id, "C12")
        XCTAssertEqual(saved.dataRowCount, 18)
        XCTAssertEqual(try XCTUnwrap(saved.values[2].number), 0.64603240393, accuracy: 1e-8)
        XCTAssertEqual(result.workbook.sheets.first?.dataRevision, sheet.dataRevision)
        let edited = try XCTUnwrap(optimization.adjustedSettings(0, to: .number(0.4), from: best.settings))
        XCTAssertEqual(edited.prefix(3).compactMap(\.number).reduce(0, +), 1, accuracy: 1e-12)
        XCTAssertNotEqual(try optimization.evaluate(edited).desirability, best.desirability)
        let profile = optimization.profile(for: 0, at: best.settings)
        XCTAssertEqual(profile.count, 41)
        XCTAssertTrue(profile.allSatisfy { $0.1 != nil })
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: destination) }
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertFalse(project.isOutdated(report))
        try MinitabProjectWriting.encode(project).write(to: destination)
        let reopened = try WorkbookReading.openProject(destination)
        let restored = try XCTUnwrap(reopened.runs.last?.responseOptimization)
        XCTAssertEqual(restored, optimization)
        XCTAssertEqual(try restored.evaluate(edited), try optimization.evaluate(edited))
    }

    func testGLMJointOptimumUsesOneProcedureAndRetainsFittedIntervals() throws {
        let x = [0.0, 0, 5, 5, 10, 10, 0, 0, 5, 5, 10, 10]
        let group = Array(repeating: Cell.text("A"), count: 6) + Array(repeating: Cell.text("B"), count: 6)
        let high = x.indices.map { i in x[i] + (i < 6 ? 0 : 2) + (i.isMultiple(of: 2) ? -0.5 : 0.5) }
        let low = x.indices.map { i in 10 - x[i] - (i < 6 ? 0 : 1) + (i.isMultiple(of: 2) ? -0.5 : 0.5) }
        let columns = [
            Column(id: "C1", name: "X", kind: .numeric, values: x.map(Cell.number)),
            Column(id: "C2", name: "Batch", kind: .text, values: group),
            Column(id: "C3", name: "Yield", kind: .numeric, values: high.map(Cell.number)),
            Column(id: "C4", name: "Quality", kind: .numeric, values: low.map(Cell.number))
        ]
        let sheet = Worksheet(id: 1, name: "GLM optimizer", rowCount: x.count, columns: columns)
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let fitted = try SessionCommands.execute("""
            GLM;
              RESPONSE C3;
              CONTINUOUS C1;
              CATEGORICAL C2.
            GLM;
              RESPONSE C4;
              CONTINUOUS C1;
              CATEGORICAL C2.
            REGRESS;
              RESPONSE C4;
              CONTINUOUS C1.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(fitted.issue)
        XCTAssertEqual(fitted.reports.count, 3)
        let options = """
            GOAL 3 3;
            MINACCEPT 0 0;
            TARGET 10 10;
            MAXACCEPT 10 10;
            HOLD 2 "A";
            CONFIDENCE 90.
            """
        let rejected = try SessionCommands.execute("MMOPT C3 C4;\n" + options, workbook: workbook,
                                                     sheetID: sheet.id, availableModels: fitted.reports)
        XCTAssertNotNil(rejected.issue)
        let selected = try SessionCommands.execute("MMOPT \"general_linear_model|1\" \"general_linear_model|2\";\n" + options,
                                                     workbook: workbook, sheetID: sheet.id, availableModels: fitted.reports)
        XCTAssertNil(selected.issue)
        let result = try XCTUnwrap(selected.reports.first?.responseOptimization)
        XCTAssertEqual(try XCTUnwrap(result.optimum.settings[0].number), 5, accuracy: 1e-5)
        XCTAssertEqual(result.optimum.settings[1], .text("A"))
        XCTAssertEqual(result.optimum.desirability, 0.5, accuracy: 1e-9)
        let estimate = try XCTUnwrap(result.optimum.responses.first?.estimate)
        XCTAssertNotNil(estimate.lower)
        XCTAssertNotNil(estimate.upper)
        XCTAssertNotNil(estimate.predictionLower)
        XCTAssertNotNil(estimate.predictionUpper)
        let alternate = try result.evaluate([.number(2), .text("A")])
        XCTAssertEqual(alternate.responses[0].value, 2, accuracy: 1e-10)
        XCTAssertEqual(alternate.responses[1].value, 8, accuracy: 1e-10)
        XCTAssertEqual(alternate.desirability, 0.4, accuracy: 1e-10)
        let grid = result.profile(for: 0, at: alternate.settings, measure: .fitted(1))
        XCTAssertEqual(grid.count, 41)
        XCTAssertEqual(try XCTUnwrap(grid[8].1), 8, accuracy: 1e-10)
        let individual = result.profile(for: 0, at: alternate.settings, measure: .individual(1))
        XCTAssertEqual(try XCTUnwrap(individual[8].1), 0.8, accuracy: 1e-10)
        let composite = result.profile(for: 0, at: alternate.settings)
        XCTAssertEqual(try XCTUnwrap(composite[8].1), 0.4, accuracy: 1e-10)
    }

    func testBinaryJointOptimumAndInteractiveMPXReport() throws {
        let source = try project("CreditSurvey.MWX", fixture: "MINITAB_LOGISTIC_SAMPLES")
        let command = """
        MMOPT MasterCard 'American Express';
        GOAL 1 3;
        MINACCEPT 0 0;
        TARGET 0 1;
        MAXACCEPT 1 1.
        """
        let execution = try execute(command, source: source)
        XCTAssertNil(execution.issue)
        let report = try XCTUnwrap(execution.reports.first)
        let optimization = try XCTUnwrap(report.responseOptimization)
        XCTAssertEqual(try XCTUnwrap(optimization.optimum.settings[0].number), 61.75498677, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(optimization.optimum.settings[1].number), 0, accuracy: 0.001)
        XCTAssertEqual(optimization.optimum.responses.map(\.name), ["MasterCard", "American Express"])
        XCTAssertEqual(optimization.optimum.responses[0].value, 0.12595684, accuracy: 1e-6)
        XCTAssertEqual(optimization.optimum.responses[1].value, 0.99162548, accuracy: 1e-6)
        XCTAssertEqual(optimization.optimum.desirability, 0.930979845, accuracy: 1e-7)
        let published = try optimization.evaluate([.number(62.1124), .number(0)])
        XCTAssertEqual(published.responses[0].value, 0.126577, accuracy: 1e-6)
        XCTAssertEqual(published.responses[1].value, 0.992297, accuracy: 1e-6)
        XCTAssertEqual(published.desirability, 0.930964, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(published.responses[0].estimate?.standardError), 0.172, accuracy: 0.001)
        XCTAssertLessThan(try optimization.evaluate([.number(0), .number(0)]).desirability, optimization.optimum.desirability)

        let project = SigmaProject(workbook: execution.workbook, runs: source.runs + [report])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.count, project.runs.count)
        let restored = try XCTUnwrap(reopened.runs.last?.responseOptimization)
        XCTAssertEqual(restored, optimization)
        XCTAssertEqual(try restored.evaluate([.number(75), .number(10_000)], includeIntervals: false),
                       try optimization.evaluate([.number(75), .number(10_000)], includeIntervals: false))
    }

    func testPoissonConstrainedPredictionAndDesirabilityStorage() throws {
        let source = try project("ResinDefects.MWX", fixture: "MINITAB_POISSON_SAMPLES")
        let command = """
        MMOPT 'Discoloration Defects';
        GOAL 1;
        MINACCEPT 0;
        TARGET 0;
        MAXACCEPT 100;
        HOLD 1 6;
        HOLD 2 115;
        HOLD 3 "large";
        START 6 115 "large";
        CONFIDENCE 95;
        DSTORE C6;
        DLEVELS 6 115 "large";
        NODEFAULT;
        TSOLUTION;
        TSTART;
        TPREDICTION.
        """
        let execution = try execute(command, source: source)
        XCTAssertNil(execution.issue)
        let report = try XCTUnwrap(execution.reports.first)
        let optimization = try XCTUnwrap(report.responseOptimization)
        XCTAssertFalse(optimization.showsPlot)
        XCTAssertEqual(report.minitabTables?.compactMap(\.title), ["Решение", "Прогноз", "Начальная точка"])
        XCTAssertEqual(optimization.optimum.settings, [.number(6), .number(115), .text("large")])
        let response = try XCTUnwrap(optimization.optimum.responses.first)
        XCTAssertEqual(response.value, 72.1682, accuracy: 0.0001)
        let estimate = try XCTUnwrap(response.estimate)
        XCTAssertEqual(try XCTUnwrap(estimate.lower), 67.5477, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(estimate.upper), 77.1047, accuracy: 0.0001)
        let stored = try XCTUnwrap(execution.worksheet.columns.first { $0.id == "C6" }?.values.first?.number)
        XCTAssertEqual(stored, 1 - response.value / 100, accuracy: 1e-12)
    }

    func testFactorialOptimumFixesCovariateAndMatchesInsulationExample() throws {
        let source = try project("InsulationProperties_model.MWX", fixture: "MINITAB_STORED_FACTORIAL_SAMPLES")
        let options = """
        GOAL 3 1 3;
        MINACCEPT 19.2189 0.4351 13.2905;
        TARGET 38.1821 0.4351 27.7156;
        MAXACCEPT 38.1821 1.60314 27.7156
        """
        let command = "MMOPT C12 C11 C10;\n" + options
        let execution = try execute(command + ".", source: source)
        XCTAssertNil(execution.issue)
        let report = try XCTUnwrap(execution.reports.first)
        let optimization = try XCTUnwrap(report.responseOptimization)
        let best = optimization.optimum
        XCTAssertEqual(best.settings[0], .text("Formula2"))
        for (value, expected) in zip(best.settings.dropFirst(), [98.48484848, 100, 45, 21.4875]) {
            XCTAssertEqual(try XCTUnwrap(value.number), expected, accuracy: 0.0001)
        }
        XCTAssertEqual(best.desirability, 0.7750, accuracy: 0.00005)
        XCTAssertEqual(best.responses[0].value, 32.34, accuracy: 0.005)
        XCTAssertEqual(best.responses[1].value, 0.6826, accuracy: 0.00005)
        XCTAssertEqual(best.responses[2].value, 25.608, accuracy: 0.0005)
        let strength = try XCTUnwrap(best.responses[0].estimate)
        XCTAssertEqual(try XCTUnwrap(strength.predictionLower), 27.25, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(strength.predictionUpper), 37.43, accuracy: 0.01)

        let held = try execute(command + ";\nHOLD 5 20.", source: source)
        XCTAssertNil(held.issue)
        XCTAssertEqual(held.reports.first?.responseOptimization?.optimum.settings.last, .number(20))
        XCTAssertNotNil(try execute(command + ";\nHOLD 5 20 21.", source: source).issue)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: execution.workbook, runs: source.runs + [report])).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        XCTAssertEqual(reopened.runs.last?.responseOptimization, optimization)
    }

    func testSavedResponseSurfaceModelUsesNaturalRangesInCodedAndNaturalUnits() throws {
        for coded in [true, false] {
            let fixture = try responseSurfaceFixture(coded: coded)
            let project = try SigmaProject.decode(SigmaProject(workbook: fixture.workbook, runs: [fixture.run]).encode())
            let sheet = try XCTUnwrap(project.workbook.sheets.first)
            XCTAssertNotNil(project.runs.first?.storedResponseSurface)
            let models = ResponseOptimizer.responseSurfaceModels(in: project.runs, sheet: sheet)
            let model = try XCTUnwrap(models.first)
            let settings = try ResponseOptimizer.factorialSettings(models: models, in: sheet, family: .responseSurface)
            let domains = Dictionary(uniqueKeysWithValues: settings.factors.map { ($0.id, $0.domain) })
            XCTAssertEqual(domains["C1"], .range(0, 10))
            XCTAssertEqual(domains["C2"], .range(0, 10))
            XCTAssertTrue(settings.covariates.isEmpty)
            let result = try ResponseOptimizer.optimize(targets: [
                .init(model: model, goal: .target, lower: 18, target: 20, upper: 22)
            ], factors: settings.factors)
            let midpoint = try result.evaluate([.number(5), .number(5)])
            XCTAssertEqual(midpoint.responses[0].value, 20, accuracy: 1e-8)
            XCTAssertEqual(result.optimum.settings.count, 2)
        }
    }

    func testCodedSurfaceRequiresNaturalUnitsForEveryModel() throws {
        let fixture = try responseSurfaceFixture(coded: true)
        let sheet = try XCTUnwrap(fixture.workbook.sheets.first)
        let current = try XCTUnwrap(ResponseOptimizer.responseSurfaceModels(
            in: [fixture.run, fixture.run], sheet: sheet).first)
        var incomplete = try XCTUnwrap(fixture.run.storedResponseSurface)
        incomplete.surfaceCoding = nil
        XCTAssertThrowsError(try ResponseOptimizer.factorialSettings(
            models: [current, .linear(incomplete, errorDF: nil)], in: sheet, family: .responseSurface))
        XCTAssertEqual(ResponseOptimizer.responseSurfaceModels(in: [fixture.run, fixture.run], sheet: sheet).count, 1)
    }

    func testResponseSurfaceSelectionExcludesScreeningFactorialAndStaleRuns() throws {
        let fixture = try responseSurfaceFixture(coded: false)
        let sheet = try XCTUnwrap(fixture.workbook.sheets.first)
        let model = try XCTUnwrap(fixture.run.storedResponseSurface)
        XCTAssertEqual(ResponseOptimizer.responseSurfaceModels(in: [fixture.run], sheet: sheet).count, 1)

        var screeningSheet = sheet
        screeningSheet.responseSurfacePlan = ResponseSurfaceAnalysis.Layout(
            kind: .definitiveScreening, alpha: nil,
            columns: try XCTUnwrap(sheet.responseSurfacePlan).columns, categorical: [])
        XCTAssertTrue(ResponseOptimizer.responseSurfaceModels(in: [fixture.run], sheet: screeningSheet).isEmpty)

        var factorialSheet = sheet
        factorialSheet.factorialLayout = FactorialAnalysis.Layout(
            factors: ["C1", "C2"], block: nil, center: nil, runOrder: nil, coded: false,
            levels: ["C1": [.number(0), .number(10)], "C2": [.number(0), .number(10)]], standardOrder: nil)
        XCTAssertTrue(ResponseOptimizer.responseSurfaceModels(in: [fixture.run], sheet: factorialSheet).isEmpty)
        XCTAssertThrowsError(try ResponseOptimizer.factorialSettings(
            models: [.linear(model, errorDF: nil)], in: factorialSheet, family: .responseSurface))

        var screeningRun = fixture.run
        screeningRun.definitiveScreening = true
        XCTAssertTrue(ResponseOptimizer.responseSurfaceModels(in: [screeningRun], sheet: sheet).isEmpty)

        var staleRun = fixture.run
        staleRun.worksheetRevision = UUID()
        XCTAssertTrue(ResponseOptimizer.responseSurfaceModels(in: [staleRun], sheet: sheet).isEmpty)

        var foreignRun = fixture.run
        foreignRun.worksheetID = sheet.id + 1
        XCTAssertTrue(ResponseOptimizer.responseSurfaceModels(in: [foreignRun], sheet: sheet).isEmpty)
    }

    private struct ResponseSurfaceFixture {
        let workbook: Workbook
        let run: AnalysisRun
    }

    private func responseSurfaceFixture(coded: Bool) throws -> ResponseSurfaceFixture {
        let axis = [-1.0, 0, 1]
        var first: [Double] = []
        var second: [Double] = []
        var values: [Double] = []
        for a in axis {
            for b in axis {
                first.append(coded ? a : 5 + 5 * a)
                second.append(coded ? b : 5 + 5 * b)
                values.append(20 + 2 * a - 3 * b - 1.5 * a * a - b * b + 2 * a * b)
            }
        }
        let x1 = Column(id: "C1", name: "Temperature", kind: .numeric, values: first.map(Cell.number))
        let x2 = Column(id: "C2", name: "Pressure", kind: .numeric, values: second.map(Cell.number))
        let response = Column(id: "C3", name: "Yield", kind: .numeric, values: values.map(Cell.number))
        let columns = FactorialAnalysis.Layout(
            factors: ["C1", "C2"], block: nil, center: nil, runOrder: nil, coded: coded,
            levels: ["C1": [.number(0), .number(10)], "C2": [.number(0), .number(10)]],
            standardOrder: nil)
        var sheet = Worksheet(id: 1, name: "Поверхность отклика", rowCount: values.count, columns: [x1, x2, response])
        sheet.responseSurfacePlan = ResponseSurfaceAnalysis.Layout(
            kind: .centralComposite, alpha: nil, columns: columns, categorical: [])
        var options = ResponseSurfaceAnalysis.Options()
        options.coded = coded
        let fit = try ResponseSurfaceAnalysis.fit(response: response, factors: [x1, x2], options: options)
        var run = AnalysisRun(
            title: ResponseSurfaceAnalysis.title, worksheet: sheet.name, worksheetID: sheet.id,
            worksheetRevision: sheet.dataRevision, inputs: [response.name] + fit.model.predictors.map(\.name),
            metrics: [])
        run.responseSurface = true
        run.storedResponseSurface = fit.model
        return ResponseSurfaceFixture(workbook: Workbook(name: "Ответная поверхность", sheets: [sheet]), run: run)
    }

    private func project(_ file: String, fixture: String) throws -> SigmaProject {
        guard let folder = ProcessInfo.processInfo.environment[fixture] else { throw XCTSkip(fixture) }
        return try WorkbookReading.openProject(URL(fileURLWithPath: folder).appendingPathComponent(file))
    }

    private func execute(_ command: String, source: SigmaProject) throws -> SessionCommands.Result {
        try SessionCommands.execute(command, workbook: source.workbook, sheetID: source.workbook.sheets[0].id,
                                    availableModels: source.runs)
    }
}
