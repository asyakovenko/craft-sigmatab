import XCTest
@testable import SigmaCore

final class PredictiveResponseOptimizerTests: XCTestCase {
    func testOpensOptimizerFromTheExactSavedPredictiveReport() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_MARS_PROJECT"] else {
            throw XCTSkip("Set MINITAB_MARS_PROJECT to InjectionProcessMultipleResponses.MPX")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let settings = ["Injection Pressure": 121.600, "Cooling Temperature": 40.7931, "Hold Pressure": 36.7306,
                        "Back Pressure": 0.400930, "Plastic Temperature": 383.297, "Plastic Flow Rate": 47.1139,
                        "Machine": 4, "Injection Temperature": 93.6917, "Mold Temperature": 532.008]
        let models = [
            (project.runs.first { $0.randomForestClassificationObjectID == 1 && $0.automaticClassificationModel == nil },
             "classification_random_forest|1", "Fill State", 0.687092303815456),
            (project.runs.first { $0.marsObjectID == 1 }, "mars_regression|1", "Extra Weight", 0.978895647483842),
            (project.runs.first { $0.treeNetRegressionObjectID == 1 }, "regression_treenet|1", "Strength", 1591.73537815355)
        ]
        for (candidate, reference, response, expected) in models {
            let run = try XCTUnwrap(candidate)
            XCTAssertEqual(PredictiveResponseOptimizer.savedModelReference(for: run, in: project), reference)
            var form = try PredictiveResponseOptimizer.form(for: run, in: project)
            XCTAssertEqual(form.objectives.map(\.name), [response])
            XCTAssertEqual(form.id, reference)
            if response == "Fill State" { form.objectives[0].selectedClasses = [.text("Nominal")] }
            for factor in form.factors { form.holds[factor.id] = [.number(try XCTUnwrap(settings[factor.name]))] }
            let command = try form.command()
            XCTAssertTrue(command.hasPrefix("GOPT \"\(reference)\";"))
            let result = try SessionCommands.execute(command, workbook: project.workbook, sheetID: sheet.id, availableModels: [run])
            XCTAssertNil(result.issue)
            XCTAssertEqual(result.workbook, project.workbook)
            XCTAssertEqual(result.reports.count, 1)
            let output = try XCTUnwrap(result.reports.first)
            XCTAssertEqual(output.predictiveOptimization?.responses, [response])
            let prediction = try XCTUnwrap(output.minitabTables?.first { $0.title == "Прогнозы" }?.rows.first?[1].number)
            XCTAssertEqual(prediction, expected, accuracy: 1e-8)

            var collision = project
            var other = run
            other.id = UUID()
            collision.runs.insert(other, at: 0)
            XCTAssertNil(PredictiveResponseOptimizer.savedModelReference(for: run, in: collision))
            XCTAssertThrowsError(try PredictiveResponseOptimizer.form(for: run, in: collision))
        }
        var changed = project
        changed.workbook.sheets[0].dataRevision = UUID()
        let stored = try XCTUnwrap(models[1].0)
        XCTAssertNil(PredictiveResponseOptimizer.savedModelReference(for: stored, in: changed))
    }

    func testSavedLinearModelDiagramSurvivesRoundTripAndRejectsStaleState() throws {
        let rows = (0..<12).map { "\(8 + 3 * $0 + $0 % 3),\($0)" }
        let book = try DelimitedWorkbook.read(Data((["Y,X"] + rows).joined(separator: "\n").utf8),
                                              name: "Linear response")
        let sheet = try XCTUnwrap(book.sheets.first)
        let fit = try LinearRegression.fit(response: sheet.columns[0], predictors: [sheet.columns[1]])
        let model = AnalysisRun(title: "Регрессия", worksheet: sheet.name, worksheetID: sheet.id,
                                worksheetRevision: sheet.dataRevision, inputs: ["Y", "X"], metrics: [],
                                regression: fit)

        let diagramResult = try SessionCommands.execute(#"MDIAGRAM "multiple_regression|1"."#,
                                                        workbook: book, sheetID: sheet.id, availableModels: [model])
        XCTAssertNil(diagramResult.issue)
        XCTAssertEqual(diagramResult.reports.count, 1)
        let diagram = try XCTUnwrap(diagramResult.reports.first)
        XCTAssertEqual(diagram.parameters.first, "model_diagram|1")

        let saved = SigmaProject(workbook: book, runs: [model, diagram])
        let reopened = try SigmaProject.decode(saved.encode())

        let gopt = """
        GOPT "model_diagram|1";
          GOAL 3;
          MINACCEPT 0;
          TARGET 50;
          MAXACCEPT 50.
        """
        let optimized = try SessionCommands.execute(gopt, workbook: reopened.workbook, sheetID: sheet.id,
                                                    availableModels: reopened.runs)
        XCTAssertNil(optimized.issue)
        XCTAssertEqual(optimized.workbook, reopened.workbook)
        XCTAssertEqual(optimized.reports.count, 1)
        XCTAssertEqual(optimized.reports.first?.predictiveOptimization?.responses, ["Y"])

        let savedModel = try XCTUnwrap(reopened.runs.first { $0.id == model.id })
        let savedDiagram = try XCTUnwrap(reopened.runs.first { $0.id == diagram.id })
        func assertRejected(_ result: SessionCommands.Result, _ reason: String,
                            file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertTrue(result.issue?.contains(reason) == true, result.issue ?? "No issue", file: file, line: line)
            XCTAssertTrue(result.reports.isEmpty, file: file, line: line)
            XCTAssertTrue(result.updatedReports.isEmpty, file: file, line: line)
            XCTAssertTrue(result.history.isEmpty, file: file, line: line)
            XCTAssertEqual(result.workbook, reopened.workbook, file: file, line: line)
        }

        var staleModel = savedModel
        staleModel.worksheetRevision = UUID()
        let staleModelResult = try SessionCommands.execute(#"MDIAGRAM "multiple_regression|1"."#,
                                                           workbook: reopened.workbook, sheetID: sheet.id,
                                                           availableModels: [staleModel])
        assertRejected(staleModelResult, "Выберите разные отклики с сохранёнными моделями на одном листе.")

        var staleDiagram = savedDiagram
        staleDiagram.worksheetRevision = UUID()
        let staleDiagramResult = try SessionCommands.execute(gopt, workbook: reopened.workbook, sheetID: sheet.id,
                                                             availableModels: [savedModel, staleDiagram])
        assertRejected(staleDiagramResult, "Для GOPT заново постройте диаграмму для актуального листа.")
    }

    func testPredictionFromOptimizerIncludesLinearIntervals() throws {
        let rows = (0..<12).map { "\(8 + 3 * $0 + $0 % 3),\($0)" }
        let book = try DelimitedWorkbook.read(Data((["Y,X"] + rows).joined(separator: "\n").utf8), name: "Linear response")
        let sheet = try XCTUnwrap(book.sheets.first)
        let fit = try LinearRegression.fit(response: sheet.columns[0], predictors: [sheet.columns[1]])
        let model = AnalysisRun(title: "Регрессия", worksheet: sheet.name, worksheetID: sheet.id,
                                worksheetRevision: sheet.dataRevision, inputs: ["Y", "X"], metrics: [], regression: fit)
        let optimized = try SessionCommands.execute("""
            GOPT "multiple_regression|1";
              GOAL 3;
              MINACCEPT 0;
              TARGET 50;
              MAXACCEPT 50.
            """, workbook: book, sheetID: sheet.id, availableModels: [model])
        XCTAssertNil(optimized.issue)
        let profile = try XCTUnwrap(optimized.reports.last)
        let project = SigmaProject(workbook: book, runs: [model, profile])
        let settings: [Cell] = [.number(4.5)]
        let prediction = try PredictiveResponseOptimizer.prediction(settings, from: profile, in: project)
        let row = try XCTUnwrap(prediction.minitabTables?[1].rows.first)
        let expected = try fit.model.predict(settings)
        XCTAssertEqual(row[0], .text("Y"))
        XCTAssertEqual(row.count, 7)
        for (actual, value) in zip(row.dropFirst(), [expected.value, expected.standardError, expected.meanLower,
                                                    expected.meanUpper, expected.predictionLower, expected.predictionUpper]) {
            XCTAssertEqual(try XCTUnwrap(actual.number), value, accuracy: 1e-10)
        }
        var changed = project
        changed.workbook.sheets[0].dataRevision = UUID()
        XCTAssertThrowsError(try PredictiveResponseOptimizer.prediction(settings, from: profile, in: changed))
    }

    func testGOPTHoldsNumericAndCategoricalPredictorsAtMissing() throws {
        let observations = (0..<84).map { row -> String in
            let x = row.isMultiple(of: 6) ? "" : String(row % 11)
            let group = row.isMultiple(of: 7) ? "" : (row.isMultiple(of: 2) ? "A" : "B")
            let y = 10 + 2 * (Int(x) ?? 8) + (group == "A" ? 0 : group == "B" ? 5 : 9)
            return "\(y),\(x),\(group)"
        }
        let book = try DelimitedWorkbook.read(Data((["Y,X,Group"] + observations).joined(separator: "\n").utf8), name: "Missing GOPT")
        let sheet = try XCTUnwrap(book.sheets.first)
        let fit = try SessionCommands.execute("MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nCATEGORICAL C3;\nNTEST;\nSMARS.",
                                              workbook: book, sheetID: sheet.id)
        XCTAssertNil(fit.issue)
        let prediction = try SessionCommands.execute("MSPREDICT 1;\nKPREDICTORS * *;\nSFIT 'Forecast'.",
                                                     workbook: fit.workbook, sheetID: sheet.id, availableModels: fit.reports)
        XCTAssertNil(prediction.issue)
        let expected = try XCTUnwrap(prediction.worksheet.columns.first { $0.name == "Forecast" }?.values.first?.number)
        let command = """
        GOPT "mars_regression|1";
          GOAL 3;
          MINACCEPT 0;
          TARGET 100;
          MAXACCEPT 100;
          HOLD 1 "";
          HOLD 2 *;
          SSOL.
        """
        let optimized = try SessionCommands.execute(command, workbook: fit.workbook, sheetID: sheet.id, availableModels: fit.reports)
        XCTAssertNil(optimized.issue)
        let run = try XCTUnwrap(optimized.reports.first)
        let profile = try XCTUnwrap(run.predictiveOptimization)
        XCTAssertEqual(profile.factors.map(\.name), ["Group", "X"])
        XCTAssertEqual(profile.solutions, [[.missing, .missing]])
        let stored = try XCTUnwrap(optimized.workbook.sheets.last)
        for (name, kind) in [("Group", Column.Kind.text), ("X", .numeric)] {
            let column = try XCTUnwrap(stored.columns.first { $0.name == name })
            XCTAssertEqual(column.kind, kind)
            XCTAssertEqual(column.values, [.missing])
        }
        let report = try XCTUnwrap(run.minitabTables?.first { $0.title == "Прогнозы" })
        XCTAssertEqual(try XCTUnwrap(report.rows.first?[1].number), expected, accuracy: 1e-10)

        let project = SigmaProject(workbook: optimized.workbook, runs: fit.reports + optimized.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.last?.predictiveOptimization, profile)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let archived = try WorkbookReading.openProject(url)
        let reopened = try XCTUnwrap(archived.runs.last?.predictiveOptimization)
        XCTAssertEqual(try reopened.evaluator(in: archived)([.missing, .missing]).responses[0].value, expected, accuracy: 1e-10)

        let ambiguous = command.replacingOccurrences(of: "HOLD 2 *", with: "HOLD 2 * 5")
        let rejected = try SessionCommands.execute(ambiguous, workbook: fit.workbook, sheetID: sheet.id, availableModels: fit.reports)
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.workbook, fit.workbook)

        let sample = ["Y,X,Group,Sample"] + observations.map { $0.contains(",,") || $0.hasSuffix(",") ? $0 + ",1" : $0 + ",0" }
        let validation = try DelimitedWorkbook.read(Data(sample.joined(separator: "\n").utf8), name: "Validation only")
        let validationSheet = try XCTUnwrap(validation.sheets.first)
        let noTrainingMissing = try SessionCommands.execute(
            "MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nCATEGORICAL C3;\nTEST C4 1;\nSMARS.",
            workbook: validation, sheetID: validationSheet.id)
        XCTAssertNil(noTrainingMissing.issue)
        let validationOnly = try SessionCommands.execute(command, workbook: noTrainingMissing.workbook,
                                                         sheetID: validationSheet.id, availableModels: noTrainingMissing.reports)
        XCTAssertTrue(validationOnly.issue?.contains("Пропуск нельзя зафиксировать") == true, validationOnly.issue ?? "No issue")
        XCTAssertEqual(validationOnly.workbook, noTrainingMissing.workbook)
        let observed = command.replacingOccurrences(of: #"HOLD 1 """#, with: #"HOLD 1 "A""#)
            .replacingOccurrences(of: "HOLD 2 *", with: "HOLD 2 5")
        let valid = try SessionCommands.execute(observed, workbook: noTrainingMissing.workbook,
                                                sheetID: validationSheet.id, availableModels: noTrainingMissing.reports)
        XCTAssertNil(valid.issue)
        XCTAssertEqual(valid.reports.first?.predictiveOptimization?.responses, ["Y"])

    }

    func testGOPTMissingSearchFindsUsefulMissingValueWithoutIgnoringHolds() throws {
        let rows = (0..<84).map { row -> String in
            let x = row.isMultiple(of: 6) ? "" : String(row % 11)
            let group = row.isMultiple(of: 7) ? "" : (row.isMultiple(of: 2) ? "A" : "B")
            return "\(10 + 2 * (Int(x) ?? 8) + (group == "A" ? 0 : group == "B" ? 5 : 9)),\(x),\(group)"
        }
        let book = try DelimitedWorkbook.read(Data((["Y,X,Group"] + rows).joined(separator: "\n").utf8), name: "MISSALLOW")
        let id = try XCTUnwrap(book.sheets.first?.id)
        let fit = try SessionCommands.execute("MARS;\nRESPONSE C1;\nCONTINUOUS C2;\nCATEGORICAL C3;\nNTEST;\nSMARS.",
                                              workbook: book, sheetID: id)
        XCTAssertNil(fit.issue)
        func run(_ options: String) throws -> SessionCommands.Result {
            try SessionCommands.execute("""
                GOPT "mars_regression|1";
                  GOAL 3;
                  MINACCEPT 0;
                  TARGET 100;
                  MAXACCEPT 100;
                  \(options)
                  STOPRULE;
                  SEARCHES 100.
                """, workbook: fit.workbook, sheetID: id, availableModels: fit.reports)
        }
        XCTAssertEqual(try run("").reports.last?.predictiveOptimization?.solutions.first, [.text("B"), .number(10)])
        for mode in [1, 2] {
            let optimized = try run("MISSALLOW \(mode);\nPREDICTORS 1 2;")
            XCTAssertNil(optimized.issue)
            let profile = try XCTUnwrap(optimized.reports.last?.predictiveOptimization)
            XCTAssertEqual(profile.solutions.first, [.missing, .number(10)])
            let project = SigmaProject(workbook: optimized.workbook, runs: fit.reports + optimized.reports)
            let reopened = try SigmaProject.decode(project.encode())
            let persisted = try XCTUnwrap(reopened.runs.last?.predictiveOptimization)
            let score = try persisted.evaluator(in: reopened)
            XCTAssertEqual(try score([.missing, .number(10)]).desirability, 0.38999997691643173, accuracy: 1e-10)
            XCTAssertNoThrow(try score([.text("B"), .missing]))
        }
        let limited = try run("MISSALLOW 2;\nPREDICTORS 2;")
        XCTAssertEqual(limited.reports.last?.predictiveOptimization?.solutions.first, [.text("B"), .number(10)])
        let held = try run("HOLD 2 7;\nMISSALLOW 1;\nPREDICTORS 1 2;")
        XCTAssertEqual(held.reports.last?.predictiveOptimization?.solutions.first, [.missing, .number(7)])
        let diagram = try SessionCommands.execute(#"MDIAGRAM "mars_regression|1"."#,
            workbook: fit.workbook, sheetID: id, availableModels: fit.reports)
        let project = SigmaProject(workbook: diagram.workbook, runs: fit.reports + diagram.reports)
        var form = try PredictiveResponseOptimizer.form(for: XCTUnwrap(diagram.reports.last), in: project)
        form.objectives[0].lower = 0
        form.objectives[0].target = 100
        form.missingStrategy = .dynamic
        XCTAssertEqual(form.missingPredictors, Set(form.factors.map(\.id)))
        form.holds[form.factors[1].id] = [.number(7)]
        form.searchLimit = .iterations(100)
        let text = try form.command()
        XCTAssertTrue(text.contains("MISSALLOW 1;\n  PREDICTORS 1;"))
        XCTAssertTrue(text.contains("STOPRULE;\n  SEARCHES 100;"))
        XCTAssertFalse(text.contains("MINDESIRE"))
        let fromForm = try SessionCommands.execute(text, workbook: project.workbook, sheetID: id, availableModels: project.runs)
        XCTAssertNil(fromForm.issue)
        XCTAssertEqual(fromForm.reports.last?.predictiveOptimization?.solutions.first, [.missing, .number(7)])
        form.missingStrategy = .heuristic
        form.searchLimit = .minutes(0)
        form.minimumDesirability = 0.8
        let timed = try form.command()
        XCTAssertTrue(timed.contains("MISSALLOW 2;\n  PREDICTORS 1;"))
        XCTAssertTrue(timed.contains("STOPRULE;\n  TIMEMINUTES 0.0;\n  MINDESIRE 0.8;"))
        let timedRun = try SessionCommands.execute(timed, workbook: project.workbook, sheetID: id, availableModels: project.runs)
        XCTAssertNil(timedRun.issue)
        form.missingPredictors = []
        XCTAssertThrowsError(try form.command())
        form.missingStrategy = nil
        form.minimumDesirability = 1.1
        XCTAssertThrowsError(try form.command())
        let mixed = try run("MISSALLOW 2;\nPREDICTORS 1;\nSDATA C4 C5;\nPREDICTORS C3 C2;")
        XCTAssertNil(mixed.issue)
        XCTAssertEqual(mixed.worksheet.columns.suffix(2).map(\.id), ["C4", "C5"])
        XCTAssertEqual(mixed.reports.last?.predictiveOptimization?.solutions.first, [.missing, .number(10)])
        for bad in ["MISSALLOW 3;", "MISSALLOW 1;\nPREDICTORS 1 1;", "MISSALLOW 1;\nPREDICTORS 3;"] {
            let invalid = try run(bad)
            XCTAssertNotNil(invalid.issue)
            XCTAssertEqual(invalid.workbook, fit.workbook)
        }
    }

    func testExplicitStopRuleWithoutDesirabilityDoesNotStopAtThePerfectScore() throws {
        let rows = (0..<10).map { "\(10 + 2 * $0 + $0 % 2),\($0)" }
        let book = try DelimitedWorkbook.read(Data((["Y,X"] + rows).joined(separator: "\n").utf8), name: "Stop rule")
        let sheet = try XCTUnwrap(book.sheets.first)
        let fit = try LinearRegression.fit(response: sheet.columns[0], predictors: [sheet.columns[1]])
        let model = AnalysisRun(title: "Регрессия", worksheet: sheet.name, worksheetID: sheet.id,
                                worksheetRevision: sheet.dataRevision, inputs: ["Y", "X"], metrics: [], regression: fit)
        func profile(_ threshold: String) throws -> PredictiveResponseOptimizer.Profile {
            let result = try SessionCommands.execute("""
                GOPT "multiple_regression|1";
                  GOAL 3;
                  MINACCEPT -1;
                  TARGET 0;
                  MAXACCEPT 0;
                  STOPRULE;
                  SEARCHES 3;
                  \(threshold)
                  TSOLUTION 100.
                """, workbook: book, sheetID: sheet.id, availableModels: [model])
            XCTAssertNil(result.issue)
            return try XCTUnwrap(result.reports.last?.predictiveOptimization)
        }
        let unboundedByDesirability = try profile("")
        let stoppedEarly = try profile("MINDESIRE 1;")
        XCTAssertGreaterThan(unboundedByDesirability.solutions.count, stoppedEarly.solutions.count)
    }

    func testGOPTStrategiesCanCombineMissingPredictorsWithoutDroppingTheOthers() throws {
        let factors = (0..<3).map {
            ResponseOptimizer.Factor(id: "C\($0 + 1)", name: "X\($0 + 1)", domain: .range(1, 1), allowsMissing: true)
        }
        let goal = ResponseOptimizer.Criterion(goal: .maximize, lower: 0, target: 1, upper: nil, weight: 1, importance: 1)
        let optimum: [Cell] = [.missing, .missing, .number(1)]
        for strategy in [ResponseOptimizer.MissingStrategy.dynamic, .heuristic] {
            let best = try ResponseOptimizer.optimizePredictive(criteria: [goal], factors: factors, limit: 1,
                seed: 12345, generations: 30, seconds: nil, stopScore: 0, missingStrategy: strategy,
                predict: { settings in [settings == optimum ? 1 : 0] }, cancellation: {})
            XCTAssertEqual(best.first?.settings, optimum)
        }
    }

    func testForestHoldsUseTrainingMissingnessAfterSavingModel() throws {
        for roles in [("Validation only", "Test"), ("Training and validation", "Training")] {
            let rows = (0..<24).map { row in row.isMultiple(of: 2) ? "2,Left,0,Training" : "8,Right,10,Training" }
            let data = ["Y,Class,X,Role"] + rows + ["2,Left,,\(roles.1)", "2,Left,,Test", "8,Right,10,Test"]
            let workbook = try DelimitedWorkbook.read(Data(data.joined(separator: "\n").utf8), name: roles.0)
            let sheet = try XCTUnwrap(workbook.sheets.first)
            for (fit, response, storedModel, selector, target) in [
                ("RRFOREST", "C1", "SRRTREE", "regression_random_forest", 10),
                ("RCFOREST", "C2", "SCTREE", "classification_random_forest", 1)
            ] {
                let fitted = try SessionCommands.execute("""
                    \(fit);
                      RESPONSE \(response);
                      CONTINUOUS C3;
                      TEST C4 'Test';
                      NTREE 12;
                      \(storedModel).
                    """, workbook: workbook, sheetID: sheet.id)
                XCTAssertNil(fitted.issue)
                let project = SigmaProject(workbook: fitted.workbook, runs: fitted.reports)
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
                defer { try? FileManager.default.removeItem(at: url) }
                try MinitabProjectWriting.encode(project).write(to: url)
                let imported = try WorkbookReading.openProject(url)
                for saved in [project, try SigmaProject.decode(project.encode()), imported] {
                    let id = try XCTUnwrap(saved.workbook.sheets.first?.id)
                    let result = try SessionCommands.execute("""
                        GOPT "\(selector)|1";
                          GOAL 3;
                          MINACCEPT 0;
                          TARGET \(target);
                          MAXACCEPT \(target);
                          HOLD 1 *.
                        """, workbook: saved.workbook, sheetID: id, availableModels: saved.runs)
                    if roles.1 == "Training" {
                        XCTAssertNil(result.issue)
                        XCTAssertEqual(result.reports.last?.predictiveOptimization?.solutions, [[.missing]])
                    } else {
                        XCTAssertTrue(result.issue?.contains("Пропуск нельзя зафиксировать") == true,
                                      "\(selector): \(result.issue ?? "No issue")")
                        XCTAssertEqual(result.workbook, saved.workbook)
                    }
                }
            }
        }
    }

    func testInjectionProcessUsesDiagramIDsToEvaluateAndOptimize() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_MARS_PROJECT"] else {
            throw XCTSkip("Set MINITAB_MARS_PROJECT to InjectionProcessMultipleResponses.MPX")
        }
        let project = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let diagramResult = try SessionCommands.execute(
            #"MDIAGRAM "classification_random_forest|1" "mars_regression|1" "regression_treenet|1";"# + "\nNODEFAULT.",
            workbook: project.workbook, sheetID: sheet.id, availableModels: project.runs)
        XCTAssertNil(diagramResult.issue)
        let diagram = try XCTUnwrap(diagramResult.reports.first)
        var saved = project
        saved.runs.append(diagram)
        let reopened = try SigmaProject.decode(saved.encode())
        let choices = PredictiveModelDiagram.choices(in: reopened, sheetID: sheet.id)
        XCTAssertTrue(Set(diagram.parameters.dropFirst()).isSubset(of: Set(choices.map(\.id))))
        let setup = try PredictiveResponseOptimizer.form(for: diagram, in: reopened)
        XCTAssertEqual(setup.objectives.map(\.name), ["Fill State", "Extra Weight", "Strength"])
        XCTAssertEqual(Set(setup.objectives[0].levels), [.text("Nominal"), .text("Overfill"), .text("Underfill")])
        XCTAssertEqual(setup.factors.map(\.name), ["Injection Pressure", "Cooling Temperature", "Hold Pressure", "Back Pressure",
                                                       "Plastic Temperature", "Plastic Flow Rate", "Machine", "Injection Temperature", "Mold Temperature"])
        var configured = setup
        configured.objectives[0].selectedClasses = [.text("Nominal")]
        configured.objectives[1].goal = .minimize
        configured.objectives[1].target = 0
        configured.objectives[1].upper = 2
        configured.objectives[2].lower = 300
        configured.objectives[2].target = 1600
        configured.objectives[2].importance = 3
        for (index, value) in [121.600, 40.7931, 36.7306, 0.400930, 383.297, 47.1139, 4, 93.6917, 532.008].enumerated() {
            configured.holds[setup.factors[index].id] = [.number(value)]
        }
        let fromForm = try SessionCommands.execute(configured.command(), workbook: reopened.workbook, sheetID: sheet.id,
                                                   availableModels: reopened.runs)
        XCTAssertNil(fromForm.issue)
        let dialogValue = try XCTUnwrap(fromForm.reports.last?.predictiveOptimization?.solutionTable?.rows[0][0].number)
        XCTAssertEqual(dialogValue, 0.8078842924482991, accuracy: 1e-10)
        let command = """
        GOPT "model_diagram|1";
          GOAL 3 1 3;
          MINACCEPT 0 0 300;
          TARGET 1 0 1600;
          MAXACCEPT 1 2 1600;
          UTWEIGHT 1 1 1;
          IMPORTANCE 1 1 3;
          OPTCLASS "classification_random_forest|1" "Nominal";
          HOLD 1 121.600;
          HOLD 2 40.7931;
          HOLD 3 36.7306;
          HOLD 4 0.400930;
          HOLD 5 383.297;
          HOLD 6 47.1139;
          HOLD 7 4;
          HOLD 8 93.6917;
          HOLD 9 532.008;
          TPREDICTION;
          TSOLUTION 1.
        """
        let fixed = try SessionCommands.execute(command, workbook: reopened.workbook,
                                                sheetID: sheet.id, availableModels: reopened.runs)
        XCTAssertNil(fixed.issue)
        XCTAssertEqual(fixed.workbook, reopened.workbook)
        let tables = try XCTUnwrap(fixed.reports.first?.minitabTables)
        let predictions = try XCTUnwrap(tables.first { $0.title == "Прогнозы" })
        XCTAssertEqual(predictions.rows.map { $0[0].text }, ["Fill State", "Extra Weight", "Strength"])
        for (row, value) in zip(predictions.rows, [0.687092303815456, 0.978895647483842, 1591.73537815355]) {
            XCTAssertEqual(try XCTUnwrap(row[1].number), value, accuracy: 1e-8)
        }
        let fixedSolution = try XCTUnwrap(tables.first { $0.title == "Решение" }?.rows.first)
        XCTAssertEqual(try XCTUnwrap(fixedSolution[0].number), 0.8078842924482991, accuracy: 1e-10)
        let classifier = try XCTUnwrap(tables.first { $0.title == "Классы отклика «Fill State»" })
        XCTAssertEqual(classifier.rows.map { $0[0].text }, ["Nominal", "Overfill", "Underfill"])
        for (row, value) in zip(classifier.rows, [0.687092, 0.236701, 0.0762062]) {
            XCTAssertEqual(try XCTUnwrap(row[1].number), value, accuracy: 0.0000005)
        }
        XCTAssertEqual(classifier.rows.map { $0[2].text }, ["Да", "Нет", "Нет"])
        XCTAssertEqual(predictions.rows.first?.last, .text("Nominal"))
        XCTAssertEqual(predictions.headers.last, "Класс")
        XCTAssertEqual(predictions.rows.dropFirst().map(\.last), [.text("—"), .text("—")])
        var resultProject = reopened
        resultProject.runs.append(contentsOf: fixed.reports)
        XCTAssertEqual(try SigmaProject.decode(resultProject.encode()).runs.last?.minitabTables, tables)
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".MPX")
        defer { try? FileManager.default.removeItem(at: archive) }
        try MinitabProjectWriting.encode(resultProject).write(to: archive)
        let exported = try WorkbookReading.openProject(archive)
        XCTAssertEqual(exported.runs.last?.minitabTables, tables)

        let differentGoal = command.replacingOccurrences(of: "\"Nominal\";", with: "\"Overfill\" \"Underfill\";")
            .replacingOccurrences(of: "TPREDICTION;", with: "NODEFAULT;")
        let solutionOnly = try SessionCommands.execute(differentGoal, workbook: reopened.workbook,
                                                       sheetID: sheet.id, availableModels: reopened.runs)
        XCTAssertNil(solutionOnly.issue)
        XCTAssertEqual(solutionOnly.reports.first?.minitabTables?.map(\.title), ["Решение"])
        let classSolution = try XCTUnwrap(solutionOnly.reports.first?.minitabTables?.first)
        let row = try XCTUnwrap(classSolution.rows.first)
        let predicted = try XCTUnwrap(classSolution.headers.firstIndex(of: "Fill State · Прогноз"))
        let desirability = try XCTUnwrap(classSolution.headers.firstIndex(of: "Fill State · Желательность"))
        let level = try XCTUnwrap(classSolution.headers.firstIndex(of: "Fill State · P(Nominal)"))
        XCTAssertEqual(row[predicted], .text("Nominal"))
        XCTAssertEqual(try XCTUnwrap(row[desirability].number), 1 - 0.687092303815456, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(row[level].number), 0.687092303815456, accuracy: 1e-10)

        let free = try SessionCommands.execute(command.replacingOccurrences(of: "HOLD 9 532.008", with: "HOLD 9 450 600"),
                                               workbook: reopened.workbook, sheetID: sheet.id, availableModels: reopened.runs)
        XCTAssertNil(free.issue)
        let freeTable = try XCTUnwrap(free.reports.first?.minitabTables?.first { $0.title == "Решение" })
        let solution = try XCTUnwrap(freeTable.rows.first)
        let mold = try XCTUnwrap(freeTable.headers.firstIndex(of: "Mold Temperature"))
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(solution[0].number), 0.8078)
        XCTAssertTrue((450...600).contains(try XCTUnwrap(solution[mold].number)))

        let profileCommand = command.replacingOccurrences(of: "HOLD 9 532.008", with: "HOLD 9 450 600")
            .replacingOccurrences(of: "TPREDICTION;", with: "NODEFAULT;")
            .replacingOccurrences(of: "TSOLUTION 1.", with: "GICECURVE.")
        let profiled = try SessionCommands.execute(profileCommand, workbook: reopened.workbook, sheetID: sheet.id,
                                                   availableModels: reopened.runs)
        XCTAssertNil(profiled.issue)
        let profileRun = try XCTUnwrap(profiled.reports.first)
        XCTAssertEqual(profileRun.minitabTables, [])
        let profile = try XCTUnwrap(profileRun.predictiveOptimization)
        XCTAssertEqual(profile.solutionTable?.rows.count, 1)
        XCTAssertNil(solutionOnly.reports.first?.predictiveOptimization)
        XCTAssertNotNil(free.reports.first?.predictiveOptimization)
        var settings = profile.solutions[0]
        let moldIndex = try XCTUnwrap(profile.factors.firstIndex { $0.name == "Mold Temperature" })
        let score = try profile.evaluator(in: reopened)
        for (temperature, desire, strength) in [
            (450.0, 0.7778041009348943, 1471.3375300243822),
            (532.008, 0.8078842924482991, 1591.73537815355),
            (600.0, 0.7913611284820995, 1881.4164860054793)
        ] {
            settings[moldIndex] = .number(temperature)
            let evaluated = try score(settings)
            XCTAssertEqual(evaluated.responses.map(\.name), ["Fill State", "Extra Weight", "Strength"])
            XCTAssertEqual(evaluated.desirability, desire, accuracy: 1e-10)
            XCTAssertEqual(evaluated.responses[0].value, 0.687092303815456, accuracy: 1e-10)
            XCTAssertEqual(evaluated.responses[2].value, strength, accuracy: 1e-8)
        }
        settings[moldIndex] = .number(601)
        XCTAssertThrowsError(try score(settings))
        var profileProject = reopened
        profileProject.runs.append(profileRun)
        XCTAssertEqual(try SigmaProject.decode(profileProject.encode()).runs.last?.predictiveOptimization, profile)
        try MinitabProjectWriting.encode(profileProject).write(to: archive)
        let archivedProfileProject = try WorkbookReading.openProject(archive)
        let archivedProfile = try XCTUnwrap(archivedProfileProject.runs.last?.predictiveOptimization)
        XCTAssertEqual(archivedProfile, profile)
        let presentation = try archivedProfile.presentation(in: archivedProfileProject)
        XCTAssertEqual(presentation.factorOrder.prefix(3).map { archivedProfile.factors[$0].name },
                       ["Mold Temperature", "Injection Pressure", "Cooling Temperature"])
        XCTAssertEqual(presentation.responseFactors.map { $0.map { archivedProfile.factors[$0].name }.sorted() }, [
            ["Back Pressure", "Cooling Temperature", "Hold Pressure", "Injection Pressure", "Plastic Flow Rate", "Plastic Temperature"],
            ["Cooling Temperature", "Hold Pressure", "Injection Pressure", "Injection Temperature", "Machine", "Mold Temperature"],
            ["Cooling Temperature", "Injection Pressure", "Machine", "Mold Temperature"],
        ])
        settings[moldIndex] = .number(532.008)
        let point = try presentation.score(settings)
        XCTAssertEqual(point.responses.map(\.name), ["Fill State", "Extra Weight", "Strength"])
        XCTAssertEqual(point.responses[0].value, 0.687092303815456, accuracy: 1e-10)
        XCTAssertEqual(point.responses[1].value, 0.978895647483842, accuracy: 1e-10)
        XCTAssertEqual(point.responses[2].value, 1591.73537815355, accuracy: 1e-8)
        XCTAssertEqual(try archivedProfile.evaluator(in: archivedProfileProject)(settings).desirability,
                       0.8078842924482991, accuracy: 1e-10)

        let originalProfileReport = try XCTUnwrap(archivedProfileProject.runs.last)
        let predictionReport = try PredictiveResponseOptimizer.prediction(settings, from: originalProfileReport, in: archivedProfileProject)
        XCTAssertEqual(predictionReport.worksheetID, originalProfileReport.worksheetID)
        let forecastTables = try XCTUnwrap(predictionReport.minitabTables)
        let settingsTable = try XCTUnwrap(forecastTables.first)
        XCTAssertEqual(settingsTable.rows.first, [.text("Mold Temperature"), .number(532.008)])
        let fitTable = forecastTables[1]
        XCTAssertEqual(fitTable.headers, ["Отклик", "Прогноз"])
        XCTAssertEqual(fitTable.rows[0], [.text("Fill State"), .text("Nominal")])
        XCTAssertEqual(try XCTUnwrap(fitTable.rows[1][1].number), 0.978895647483842, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(fitTable.rows[2][1].number), 1591.73537815355, accuracy: 1e-8)
        let classRows = forecastTables[2].rows
        XCTAssertEqual(classRows.map { $0[0] }, [.text("Nominal"), .text("Overfill"), .text("Underfill")])
        XCTAssertEqual(classRows.map { $0[2] }, [.text("Да"), .text("Нет"), .text("Нет")])
        XCTAssertEqual(classRows.compactMap { $0[1].number }.reduce(0, +), 1, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(forecastTables.last?.rows.last?[1].number), point.desirability, accuracy: 1e-10)
        var predictionProject = archivedProfileProject
        predictionProject.runs.append(predictionReport)
        XCTAssertEqual(try SigmaProject.decode(predictionProject.encode()).runs.last?.minitabTables, forecastTables)
        try MinitabProjectWriting.encode(predictionProject).write(to: archive, options: .atomic)
        XCTAssertEqual(try WorkbookReading.openProject(archive).runs.last?.minitabTables, forecastTables)

        let store = command.replacingOccurrences(of: "HOLD 9 532.008;", with: "HOLD 9 450 600;\nSTOPRULE;\nSEARCHES 0;")
            .replacingOccurrences(of: "TPREDICTION;", with: "NODEFAULT;")
            .replacingOccurrences(of: "TSOLUTION 1.", with: "TSOLUTION 3;\nSSOL;\nNUMSOL 2;\nWORKSHEET \"Оптимум\".")
        let stored = try SessionCommands.execute(store, workbook: reopened.workbook, sheetID: sheet.id,
                                                 availableModels: reopened.runs)
        XCTAssertNil(stored.issue)
        XCTAssertTrue(stored.updatesFormulaModeOrAllSheets)
        XCTAssertEqual(Array(stored.workbook.sheets.dropLast()), reopened.workbook.sheets)
        let reported = try XCTUnwrap(stored.reports.first?.minitabTables?.first { $0.title == "Решение" })
        XCTAssertEqual(reported.rows.count, 3)
        let scores = try reported.rows.map { try XCTUnwrap($0[0].number) }
        XCTAssertEqual(scores, scores.sorted(by: >))
        let storedMold = try XCTUnwrap(reported.headers.firstIndex(of: "Mold Temperature"))
        let temperatures = try reported.rows.map { try XCTUnwrap($0[storedMold].number) }
        XCTAssertEqual(Set(temperatures).count, 3)
        XCTAssertTrue(temperatures.allSatisfy { (450...600).contains($0) })
        let destination = try XCTUnwrap(stored.workbook.sheets.last)
        XCTAssertEqual(destination.name, "Оптимум")
        XCTAssertEqual(destination.rowCount, 2)
        XCTAssertEqual(destination.columns.map(\.name), reported.headers)
        for column in destination.columns.indices {
            XCTAssertEqual(destination.columns[column].values, reported.rows.prefix(2).map { $0[column] })
        }
        XCTAssertEqual(destination.columns.first { $0.name == "Fill State · Прогноз" }?.kind, .text)
        XCTAssertEqual(destination.columns.first { $0.name == "Machine" }?.kind, .numeric)
        var savedSolutions = reopened
        savedSolutions.workbook = stored.workbook
        savedSolutions.runs.append(contentsOf: stored.reports)
        XCTAssertEqual(try SigmaProject.decode(savedSolutions.encode()).workbook.sheets.last, destination)
        try MinitabProjectWriting.encode(savedSolutions).write(to: archive, options: .atomic)
        let reopenedSolutions = try WorkbookReading.openProject(archive)
        XCTAssertEqual(reopenedSolutions.workbook.sheets.last?.columns.map(\.values), destination.columns.map(\.values))
        XCTAssertEqual(reopenedSolutions.runs.last?.minitabTables?.first { $0.title == "Решение" }, reported)

        let topTwo = try SessionCommands.execute(store.replacingOccurrences(of: "TSOLUTION 3;", with: "TSOLUTION 3;\nIMPSHOW 2;"),
                                                 workbook: reopened.workbook, sheetID: sheet.id, availableModels: reopened.runs)
        XCTAssertNil(topTwo.issue)
        let abbreviated = try XCTUnwrap(topTwo.reports.first?.minitabTables?.first { $0.title == "Решение" })
        XCTAssertEqual(Array(abbreviated.headers.suffix(2)), ["Mold Temperature", "Injection Pressure"])
        XCTAssertEqual(abbreviated.headers.count, reported.headers.count - 7)
        XCTAssertEqual(topTwo.workbook.sheets.last?.columns, destination.columns)

        let graphCommand = store.replacingOccurrences(of: "TSOLUTION 3;", with: "GICECURVE;\nTSOLUTION 3;\nIMPSHOW 2;")
        let chart = try SessionCommands.execute(graphCommand, workbook: reopened.workbook, sheetID: sheet.id,
                                                availableModels: reopened.runs)
        XCTAssertNil(chart.issue)
        let chartRun = try XCTUnwrap(chart.reports.first)
        let chartProfile = try XCTUnwrap(chartRun.predictiveOptimization)
        XCTAssertEqual(chartProfile.solutionTable, abbreviated)
        XCTAssertEqual(chartProfile.solutions.count, 3)
        let chartProject = SigmaProject(workbook: chart.workbook, runs: reopened.runs + chart.reports)
        let chartDecoded = try SigmaProject.decode(chartProject.encode())
        XCTAssertEqual(chartDecoded.runs.last?.predictiveOptimization?.solutionTable, abbreviated)
        try MinitabProjectWriting.encode(chartProject).write(to: archive, options: .atomic)
        let chartReopened = try WorkbookReading.openProject(archive)
        let profileReopened = try XCTUnwrap(chartReopened.runs.last?.predictiveOptimization)
        XCTAssertEqual(profileReopened.solutionTable, abbreviated)
        let third = try profileReopened.evaluator(in: chartReopened)(profileReopened.solutions[2])
        XCTAssertEqual(third.desirability, try XCTUnwrap(abbreviated.rows[2][0].number), accuracy: 1e-12)

        let importedRun = try XCTUnwrap(chartReopened.runs.last)
        var custom = profileReopened.solutions[2]
        let temperature = try XCTUnwrap(profileReopened.factors.firstIndex { $0.name == "Mold Temperature" })
        custom[temperature] = .number(587.586206896552)
        let amended = try PredictiveResponseOptimizer.appendingSettings(custom, to: importedRun, in: chartReopened)
        let amendedProfile = try XCTUnwrap(amended.predictiveOptimization)
        XCTAssertEqual(amended.minitabTables, importedRun.minitabTables)
        XCTAssertEqual(amendedProfile.solutions, profileReopened.solutions + [custom])
        let amendedTable = try XCTUnwrap(amendedProfile.solutionTable)
        XCTAssertEqual(amendedTable.headers, abbreviated.headers)
        XCTAssertEqual(Array(amendedTable.rows.dropLast()), abbreviated.rows)
        let customRow = try XCTUnwrap(amendedTable.rows.last)
        XCTAssertEqual(try XCTUnwrap(customRow[0].number), 0.7954320104029032, accuracy: 1e-12)
        XCTAssertEqual(customRow[2], .text("Nominal"))
        XCTAssertEqual(try XCTUnwrap(customRow[3].number), 0.687092303815456, accuracy: 1e-12)
        XCTAssertEqual(customRow.suffix(2), [.number(587.586206896552), .number(121.6)])
        var edited = chartReopened
        edited.runs[edited.runs.count - 1] = amended
        XCTAssertEqual(try PredictiveResponseOptimizer.appendingSettings(custom, to: amended, in: edited), amended)
        var outOfRange = custom
        outOfRange[temperature] = .number(601)
        XCTAssertThrowsError(try PredictiveResponseOptimizer.appendingSettings(outOfRange, to: amended, in: edited))
        XCTAssertEqual(try SigmaProject.decode(edited.encode()).runs.last?.predictiveOptimization, amendedProfile)
        try MinitabProjectWriting.encode(edited).write(to: archive, options: .atomic)
        let editedAgain = try WorkbookReading.openProject(archive)
        XCTAssertEqual(editedAgain.runs.last?.predictiveOptimization, amendedProfile)
        XCTAssertEqual(editedAgain.workbook.sheets.last?.columns.map(\.values), chartReopened.workbook.sheets.last?.columns.map(\.values))

        XCTAssertEqual(try PredictiveResponseOptimizer.appendingSettings(custom, to: importedRun, in: chartReopened,
                                                                         onlyIfBetter: true), importedRun)
        var better = custom
        better[temperature] = .number(535.25)
        let sourceProfile = try XCTUnwrap(importedRun.predictiveOptimization)
        let sourceEvaluator = try sourceProfile.evaluator(in: chartReopened)
        XCTAssertTrue(try sourceProfile.isImprovement(sourceEvaluator(better), score: sourceEvaluator))
        XCTAssertFalse(try sourceProfile.isImprovement(sourceEvaluator(custom), score: sourceEvaluator))
        let improved = try PredictiveResponseOptimizer.appendingSettings(better, to: importedRun, in: chartReopened, onlyIfBetter: true)
        let best = try XCTUnwrap(improved.predictiveOptimization)
        XCTAssertEqual(best.solutions.last, better)
        XCTAssertGreaterThan(try XCTUnwrap(best.solutionTable?.rows.last?.first?.number),
                             try XCTUnwrap(abbreviated.rows[0][0].number))
        var withImprovement = chartReopened
        withImprovement.runs[withImprovement.runs.count - 1] = improved
        let originalScore = try XCTUnwrap(abbreviated.rows[0][0].number)
        let bestScore = try XCTUnwrap(best.solutionTable?.rows.last?.first?.number)
        let evaluate = try best.evaluator(in: withImprovement)
        let candidates = [535.15, 535.2, 535.3, 535.35, 535.4, 535.5].map { value in
            var settings = better
            settings[temperature] = .number(value)
            return settings
        }
        let between = try XCTUnwrap(candidates.first { settings in
            let score = try evaluate(settings).desirability
            return score > originalScore && score < bestScore
        })
        XCTAssertFalse(try best.isImprovement(evaluate(between), score: evaluate))
        XCTAssertFalse(try best.isImprovement(evaluate(better), score: evaluate))
        XCTAssertEqual(try PredictiveResponseOptimizer.appendingSettings(between, to: improved, in: withImprovement,
                                                                         onlyIfBetter: true), improved)

        let graphOne = try SessionCommands.execute(graphCommand.replacingOccurrences(of: "TSOLUTION 3;", with: "TSOLUTION 1;"),
                                                   workbook: reopened.workbook, sheetID: sheet.id, availableModels: reopened.runs)
        XCTAssertNil(graphOne.issue)
        XCTAssertEqual(graphOne.reports.first?.predictiveOptimization?.solutions.count, 1)
        XCTAssertEqual(graphOne.reports.first?.predictiveOptimization?.solutionTable?.rows.count, 1)
        XCTAssertEqual(graphOne.workbook.sheets.last?.rowCount, 2)

        let predictorNames = ["Injection Pressure", "Cooling Temperature", "Hold Pressure", "Back Pressure",
                              "Plastic Temperature", "Plastic Flow Rate", "Machine", "Injection Temperature", "Mold Temperature"]
        let predictorIDs = try predictorNames.map { name in try XCTUnwrap(destination.columns.first { $0.name == name }?.id) }
        let batch = command.components(separatedBy: "  HOLD 1")[0] + """
          NODEFAULT;
          SDATA C20-C29;
          PREDICTORS \(predictorIDs.joined(separator: " ")).
        """
        let scored = try SessionCommands.execute(batch, workbook: stored.workbook, sheetID: destination.id,
                                                 availableModels: reopened.runs)
        if let issue = scored.issue { return XCTFail(issue) }
        XCTAssertEqual(scored.worksheet.columns.count, destination.columns.count + 10)
        XCTAssertEqual(Array(scored.worksheet.columns.prefix(destination.columns.count)), destination.columns)
        XCTAssertEqual(Array(scored.workbook.sheets.dropLast()), reopened.workbook.sheets)
        for (index, column) in scored.worksheet.columns.suffix(10).enumerated() {
            XCTAssertEqual(column.values, reported.rows.prefix(2).map { $0[index] })
        }
        XCTAssertEqual(scored.worksheet.columns.first { $0.id == "C22" }?.kind, .text)
        let wrongWidth = try SessionCommands.execute(batch.replacingOccurrences(of: "C20-C29", with: "C20-C28"),
                                                     workbook: stored.workbook, sheetID: destination.id, availableModels: reopened.runs)
        XCTAssertNotNil(wrongWidth.issue)
        XCTAssertTrue(wrongWidth.workbook == stored.workbook)

        let zeroImportance = """
        GOPT "regression_treenet|2";
          GOAL 3;
          MINACCEPT 300;
          TARGET 1600;
          MAXACCEPT 1600;
          HOLD 1 121.6;
          HOLD 2 93.6917;
          HOLD 3 40.7931;
          HOLD 4 532.008;
          HOLD 5 4;
          NODEFAULT;
          TSOLUTION 1.
        """
        let important = try SessionCommands.execute(zeroImportance, workbook: reopened.workbook, sheetID: sheet.id,
                                                   availableModels: reopened.runs)
        XCTAssertNil(important.issue)
        let kept = try XCTUnwrap(important.reports.first?.minitabTables?.first?.headers)
        XCTAssertFalse(kept.contains("Injection Temperature"))
        let allPredictors = try SessionCommands.execute(zeroImportance.replacingOccurrences(of: "TSOLUTION 1.", with: "TSOLUTION 1;\nIMPSHOW -1."),
                                                       workbook: reopened.workbook, sheetID: sheet.id, availableModels: reopened.runs)
        XCTAssertNil(allPredictors.issue)
        let shown = try XCTUnwrap(allPredictors.reports.first?.minitabTables?.first?.headers)
        XCTAssertEqual(shown, kept + ["Injection Temperature"])

        let invalidStorage = try SessionCommands.execute(store.replacingOccurrences(of: "NUMSOL 2", with: "NUMSOL 0"),
                                                          workbook: reopened.workbook, sheetID: sheet.id, availableModels: reopened.runs)
        XCTAssertNotNil(invalidStorage.issue)
        XCTAssertEqual(invalidStorage.workbook, reopened.workbook)
        XCTAssertTrue(invalidStorage.reports.isEmpty)

        let invalid = try SessionCommands.execute(command.replacingOccurrences(of: "HOLD 9 532.008", with: "HOLD 99 532.008"),
                                                  workbook: reopened.workbook, sheetID: sheet.id, availableModels: reopened.runs)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.reports.isEmpty)
        XCTAssertEqual(invalid.workbook, reopened.workbook)
    }

    func testGroupedBinaryReportLabelsThePredictedEventWhileOptimizingNonEvent() throws {
        let csv = "Factor,Events,Trials\nA,2,10\nB,8,10\nA,4,10\nB,4,10"
        let workbook = try DelimitedWorkbook.read(Data(csv.utf8), name: "Grouped GOPT")
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let result = try SessionCommands.execute("""
        GZLM;
          RESPONSE C2 C3;
          BINOMIAL;
          CATEGORICAL C1.
        GOPT "binary_logistic_regression|1";
          GOAL 3;
          MINACCEPT 0;
          TARGET 1;
          MAXACCEPT 1;
          OPTCLASS "binary_logistic_regression|1" "Non-event";
          HOLD 1 "B";
          NODEFAULT;
          TPREDICTION.
        """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.last?.minitabTables)
        XCTAssertEqual(tables.map(\.title), ["Прогнозы", "Классы отклика «Events»"])
        let prediction = try XCTUnwrap(tables.first?.rows.first)
        XCTAssertEqual(prediction.last, .text("Event"))
        XCTAssertEqual(try XCTUnwrap(prediction[1].number), 0.4, accuracy: 1e-10)
        let classes = try XCTUnwrap(tables.last?.rows)
        XCTAssertEqual(classes.map { $0[0].text }, ["Event", "Non-event"])
        XCTAssertEqual(classes.map { $0[2].text }, ["Нет", "Да"])
        XCTAssertEqual(try XCTUnwrap(classes[0][1].number), 0.6, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(classes[1][1].number), 0.4, accuracy: 1e-10)

        let data = try SessionCommands.execute("""
        GOPT "binary_logistic_regression|1";
          GOAL 3;
          MINACCEPT 0;
          TARGET 1;
          MAXACCEPT 1;
          OPTCLASS "binary_logistic_regression|1" "Non-event";
          NODEFAULT;
          SDATA C4-C7;
          PREDICTORS C1.
        """, workbook: result.workbook, sheetID: sheet.id, availableModels: result.reports)
        if let issue = data.issue { return XCTFail(issue) }
        let binary = Array(data.worksheet.columns.suffix(4))
        XCTAssertEqual(binary.map(\.id), ["C4", "C5", "C6", "C7"])
        XCTAssertEqual(binary[1].values, [.text("Non-event"), .text("Event"), .text("Non-event"), .text("Event")])
        XCTAssertEqual(try XCTUnwrap(binary[0].values[0].number), 0.7, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(binary[2].values[1].number), 0.6, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(binary[3].values[1].number), 0.4, accuracy: 1e-10)
    }
}
