import XCTest
@testable import SigmaCore

final class TreeNetRegressionTests: XCTestCase {
    func testAutomaticRegressionDependenceUsesStoredWinnerAndInheritsWorksheet() throws {
        let rows = (0..<24).map { index in
            let a = index % 2
            let b = index / 2 % 2
            return "\(4 * a + 8 * b),\(a),\(b)"
        }
        var workbook = try DelimitedWorkbook.read(
            Data((["Response,A,B"] + rows).joined(separator: "\n").utf8), name: "Training")
        let sheet = workbook.sheets[0]
        let fit = try SessionCommands.execute("""
            BRTREE;
              RESPONSE C1;
              CONTINUOUS C2 C3;
              NTEST;
              NTREE 1;
              SUBSAMPLE 1;
              SBRTREE.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(fit.issue)
        var winner = try XCTUnwrap(fit.reports.first)
        winner.automaticRegressionObjectID = 1
        var other = AnalysisRun(title: "Random Forests Regression", worksheet: sheet.name, worksheetID: sheet.id,
                                worksheetRevision: sheet.dataRevision, inputs: [], metrics: [])
        other.automaticRegressionObjectID = 2
        let active = try workbook.addSheet(name: "Other sheet")
        let single = try SessionCommands.execute("ARGOPART 1 C2-C3.", workbook: workbook, sheetID: active,
                                                availableModels: [winner, other])
        XCTAssertNil(single.issue)
        XCTAssertEqual(single.reports.map(\.inputs), [["A"], ["B"]])
        XCTAssertEqual(single.reports.map(\.worksheetID), [sheet.id, sheet.id])
        XCTAssertEqual(single.history.map(\.worksheet), [sheet.name])
        XCTAssertEqual(single.workbook, workbook)

        let paired = try SessionCommands.execute("""
            ARGTPART 1 C2 C3;
              SURFACE;
              CONTOUR.
            """, workbook: workbook, sheetID: active, availableModels: [winner, other])
        XCTAssertNil(paired.issue)
        let tables = try XCTUnwrap(paired.reports.first?.minitabTables)
        XCTAssertEqual(ContourPlot.plots(in: tables).count, 1)
        XCTAssertEqual(ScatterPlot3D.plots(in: tables).count, 1)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        let project = SigmaProject(workbook: workbook, runs: [winner] + single.reports + paired.reports)
        try MinitabProjectWriting.encode(project).write(to: file)
        let reopened = try WorkbookReading.openProject(file)
        let repeated = try SessionCommands.execute("ARGTPART 1 C2 C3;\nSURFACE;\nCONTOUR.",
                                                  workbook: reopened.workbook, sheetID: try XCTUnwrap(reopened.workbook.sheets.last?.id),
                                                  availableModels: reopened.runs)
        XCTAssertNil(repeated.issue)
        let rebuiltTables = try XCTUnwrap(repeated.reports.first?.minitabTables)
        XCTAssertEqual(rebuiltTables.filter { $0.headers != ["Параметры"] }, tables.filter { $0.headers != ["Параметры"] })
        let originalSettings = tables.filter { $0.headers == ["Параметры"] }
        let rebuiltSettings = rebuiltTables.filter { $0.headers == ["Параметры"] }
        XCTAssertEqual(rebuiltSettings.map(\.section), originalSettings.map(\.section))
        for (original, rebuilt) in zip(originalSettings, rebuiltSettings) {
            let before = try JSONSerialization.jsonObject(with: Data(original.rows[0][0].text.utf8))
            let after = try JSONSerialization.jsonObject(with: Data(rebuilt.rows[0][0].text.utf8))
            XCTAssertEqual(try XCTUnwrap(before as? NSDictionary), try XCTUnwrap(after as? NSDictionary))
        }

        for command in ["ARGOPART 2 C2.", "ARGOPART 1 C2 C2.", "ARGOPART 1 C1.",
                        "ARGTPART 1 C2 C3 C2.", "ARGTPART 1 C2 C2.", "ARGTPART 1 C2 C3;\n  OTHER."] {
            let rejected = try SessionCommands.execute(command, workbook: workbook, sheetID: active,
                                                       availableModels: [winner, other])
            XCTAssertNotNil(rejected.issue, command)
            XCTAssertTrue(rejected.reports.isEmpty, command)
            XCTAssertEqual(rejected.workbook, workbook, command)
        }

        var edited = workbook
        edited.sheets[0].columns[1].values[0] = .number(3)
        edited.sheets[0].dataRevision = UUID()
        let stale = try SessionCommands.execute("ARGOPART 1 C2.", workbook: edited, sheetID: active,
                                               availableModels: [winner])
        XCTAssertNotNil(stale.issue)
        XCTAssertTrue(stale.reports.isEmpty)
    }

    func testPredictsWithOfficialInjectionProcessTreeNetModels() throws {
        guard let path = ProcessInfo.processInfo.environment["MINITAB_MARS_PROJECT"] else {
            throw XCTSkip("Set MINITAB_MARS_PROJECT to InjectionProcessMultipleResponses.MPX")
        }
        let imported = try WorkbookReading.openProject(URL(fileURLWithPath: path))
        let project = try SigmaProject.decode(imported.encode())
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        let first = try XCTUnwrap(project.runs.first { $0.treeNetRegressionObjectID == 1 })
        XCTAssertEqual(first.treeNetPredictionInputs.map(\.name),
                       ["Mold Temperature", "Injection Pressure", "Cooling Temperature", "Machine"])

        XCTAssertFalse(first.canTuneTreeNetModel)
        let command = """
        BRPREDICT 1;
        KPREDICTORS 532.008 121.6 40.7931 4;
        KPREDICTORS 532.008 121.6 40.7931 1;
        KPREDICTORS 532.008 121.6 40.7931 *;
        KPREDICTORS 691.8 121.6 40.7931 4;
        KPREDICTORS * 121.6 40.7931 4.
        """
        let prediction = try SessionCommands.execute(command, workbook: project.workbook, sheetID: sheet.id,
                                                      availableModels: project.runs)
        XCTAssertNil(prediction.issue)
        let fits = try XCTUnwrap(prediction.reports.first?.minitabTables?.first?.rows.compactMap { $0.last?.number })
        let expected = [1591.735378153547, 694.0762293473811, 1285.7641567181133, 2057.878714345731, 625.7501035169122]
        XCTAssertEqual(fits.count, expected.count)
        for (fit, reference) in zip(fits, expected) { XCTAssertEqual(fit, reference, accuracy: 1e-9) }
        XCTAssertEqual((try XCTUnwrap(fits.first) * 100).rounded() / 100, 1591.74)

        let second = try SessionCommands.execute("BRPREDICT 2;\nKPREDICTORS 532.008 121.6 40.7931 93.6917 4.",
                                                 workbook: project.workbook, sheetID: sheet.id, availableModels: project.runs)
        XCTAssertNil(second.issue)
        let secondFit = try XCTUnwrap(second.reports.first?.minitabTables?.first?.rows.first?.last?.number)
        XCTAssertEqual(secondFit, 934.2083191891545, accuracy: 1e-9)

        let byColumn = try SessionCommands.execute("BRPREDICT 1;\nCPREDICTORS C11 C3 C5 C1;\nSFIT C25.",
                                                   workbook: project.workbook, sheetID: sheet.id, availableModels: project.runs)
        XCTAssertNil(byColumn.issue)
        let stored = try XCTUnwrap(byColumn.worksheet.columns.first { $0.id == "C25" })
        XCTAssertEqual(stored.values.compactMap(\.number).count, 1_408)
    }

    @MainActor
    func testCompactTreeNetOnlyRestoresAnExactModelFromItsOwnGroup() throws {
        let rows = (0..<24).map { $0 < 12 ? "2,0" : "10,1" }
        let book = try DelimitedWorkbook.read(Data((["Y,X"] + rows).joined(separator: "\n").utf8), name: "Study")
        let result = try SessionCommands.execute("""
            BRTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              NTEST;
              NTREE 1;
              LRATE 0.1;
              SUBSAMPLE 1;
              NODEFAULT;
              SBRTREE.
            """, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        try MinitabProjectWriting.encode(project).write(to: url)
        var imported = try WorkbookReading.openProject(url)
        let model = try XCTUnwrap(imported.runs.first?.storedTreeNetRegression)
        let ordinary = try imported.fileContents(protection: nil)
        XCTAssertNil(ordinary.compatibilityWarning)
        let padding = (WorkbookReading.maxFile - ordinary.data.count) / 4 * 3
        imported.dialogSettings = ["fixture": Data(count: padding)]
        let file = try imported.fileContents(protection: nil)
        XCTAssertTrue(file.compatibilityWarning?.contains("beta.1") == true)
        var reopened = try SigmaProject.decode(file.data)
        XCTAssertTrue(reopened == imported)
        XCTAssertEqual(reopened.runs.first?.storedTreeNetRegression, model)
        XCTAssertNil(reopened.runs.first?.storedRandomForestRegression)
        reopened.dialogSettings = nil
        XCTAssertNil(try reopened.fileContents(protection: nil).compatibilityWarning)

        // Same underlying type, but changing the family must not allow reconstruction.
        imported.runs[0].storedTreeNetRegression = nil
        imported.runs[0].storedRandomForestRegression = model
        XCTAssertThrowsError(try imported.encode())
    }

    func testBRTMODELComparesCombinationsAndRetunesAfterReopening() async throws {
        let rows = (0..<24).map { $0 < 12 ? "2,0" : "10,1" }
        let book = try DelimitedWorkbook.read(Data((["Y,X"] + rows).joined(separator: "\n").utf8), name: "Tuning")
        let id = try XCTUnwrap(book.sheets.first?.id)
        let first = try await SessionCommands.executeInBackground("""
            BRTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              NTEST;
              NTREE 1;
              LRATE 0.1;
              SUBSAMPLE 1;
              NODEFAULT;
              SFIT C3;
              SBRTREE.
            BRTMODEL 1;
              LRATE 1 0.1;
              SUBSAMPLE 1 0.75;
              FULLCOMB.
            """, workbook: book, sheetID: id)
        XCTAssertNil(first.issue)
        let tuned = try XCTUnwrap(first.reports.last)
        XCTAssertEqual(tuned.treeNetRegressionObjectID, 2)
        XCTAssertEqual(tuned.storedTreeNetRegression?.rate, 1)
        XCTAssertEqual(tuned.minitabTables?.first?.rows.count, 4)
        let appended = try XCTUnwrap(first.worksheet.columns.first { $0.name == "Fit_1" })
        XCTAssertNotEqual(first.worksheet.columns.first { $0.id == "C3" }?.values, appended.values)

        let project = SigmaProject(workbook: first.workbook, runs: first.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let input = try XCTUnwrap(reopened.workbook.sheets.first)
        let second = try await SessionCommands.executeInBackground("""
            BRTMODEL 2;
              MAXNODE 2 3;
              SUBSAMPLE 0.75 1.
            BRPREDICT 3;
              KPREDICTORS 0;
              KPREDICTORS 1.
            """, workbook: reopened.workbook, sheetID: input.id, availableModels: reopened.runs)
        XCTAssertNil(second.issue)
        XCTAssertEqual(second.reports.first?.storedTreeNetRegression?.rate, 1)
        XCTAssertEqual(second.reports.first?.minitabTables?.first?.rows.count, 3)
        XCTAssertEqual(second.reports.last?.minitabTables?.first?.rows, [[.number(0), .number(2)], [.number(1), .number(10)]])
        XCTAssertNotNil(second.worksheet.columns.first { $0.name == "Fit_2" })
    }

    func testBRTMODELUsesAlternativeFromReopenedDiscoveryAndAppendsFits() throws {
        let rows = (0..<24).map { row -> String in
            let signal = row / 12
            return "\(2 + signal * 8),\(signal),\(row % 2),1"
        }
        let data = Data((["Y,Signal,Unrelated,Constant"] + rows).joined(separator: "\n").utf8)
        let book = try DelimitedWorkbook.read(data, name: "Alternative")
        let id = book.sheets[0].id
        let training = try SessionCommands.execute("""
            BRTREE;
              RESPONSE C1;
              CONTINUOUS C2-C4;
              NTEST;
              NTREE 1;
              MAXNODE 2;
              SUBSAMPLE 1;
              LRATE 1;
              BOTTOM;
              CORE C2;
              SFIT C5;
              SBRTREE.
            """, workbook: book, sheetID: id)
        XCTAssertNil(training.issue)
        let project = SigmaProject(workbook: training.workbook, runs: training.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let input = try XCTUnwrap(reopened.workbook.sheets.first)
        let alternative = try SessionCommands.execute("""
            BRTMODEL 1;
              PEMODEL 2.
            BRPREDICT 2;
              KPREDICTORS 0;
              KPREDICTORS 1.
            """, workbook: reopened.workbook, sheetID: input.id, availableModels: reopened.runs)
        XCTAssertNil(alternative.issue)
        let selected = try XCTUnwrap(alternative.reports.first)
        XCTAssertEqual(selected.treeNetRegressionObjectID, 2)
        XCTAssertEqual(selected.treeNetPredictionInputs.map(\.name), ["Signal"])
        XCTAssertEqual(alternative.worksheet.columns.first { $0.id == "C5" }, input.columns.first { $0.id == "C5" })
        let appended = try XCTUnwrap(alternative.worksheet.columns.first { $0.name == "Fit_1" })
        XCTAssertEqual(appended.values, input.columns.first { $0.id == "C5" }?.values)
        XCTAssertEqual(alternative.reports.last?.minitabTables?.first?.rows,
                       [[.number(0), .number(2)], [.number(1), .number(10)]])

        let tuned = try SessionCommands.execute("""
            BRTMODEL 2;
              MAXTDEPTH 2;
              NPRED 1 50.
            """, workbook: alternative.workbook, sheetID: input.id, availableModels: alternative.reports)
        XCTAssertNil(tuned.issue)
        let tunedRun = try XCTUnwrap(tuned.reports.first)
        XCTAssertEqual(tunedRun.treeNetRegressionObjectID, 3)
        XCTAssertEqual(tunedRun.treeNetPredictionInputs.map(\.name), ["Signal"])
        XCTAssertEqual(tunedRun.minitabTables?.first?.rows.count, 1)
        XCTAssertEqual(tunedRun.storedTreeNetRegression?.tuning?.parameters.depth, 2)
    }

    func testBRTREEEliminationKeepsCoreAndDistinguishesTopFromBottom() throws {
        let rows = (0..<24).map { row -> String in
            let signal = row / 12
            return "\(2 + signal * 8),\(signal),\(row % 2),1"
        }
        let data = Data((["Y,Signal,Unrelated,Constant"] + rows).joined(separator: "\n").utf8)
        let workbook = try DelimitedWorkbook.read(data, name: "Elimination")
        let id = workbook.sheets[0].id
        for (clause, expectedRemaining, expectedRemoved) in [
            ("BOTTOM;\n  CORE C2;\n  BOTH", 1.0, "Unrelated, Constant"),
            ("BOTTOM;\n  CORE C3", 1.0, "Constant, Signal"),
            ("TOP", 2.0, "Signal"),
        ] {
            let result = try SessionCommands.execute("""
                BRTREE;
                  RESPONSE C1;
                  CONTINUOUS C2-C4;
                  CVTEST 3;
                  NTREE 1;
                  MAXNODE 2;
                  SUBSAMPLE 1;
                  LRATE 1;
                  \(clause);
                  NSTEP 1;
                  PCOUNT 1;
                  SBRTREE.
                """, workbook: workbook, sheetID: id)
            XCTAssertNil(result.issue)
            let report = try XCTUnwrap(result.reports.first)
            let comparison = try XCTUnwrap(report.minitabTables?.first { $0.section == "TreeNet · Отбор предикторов" })
            let reduced = try XCTUnwrap(comparison.rows.dropFirst().first)
            XCTAssertEqual(comparison.rows.count, 2)
            XCTAssertEqual(reduced[2].number, expectedRemaining)
            XCTAssertEqual(reduced.last?.text, expectedRemoved)
            if clause == "TOP" {
                XCTAssertEqual(report.treeNetPredictionInputs.map(\.name), ["Signal", "Unrelated", "Constant"])
                XCTAssertTrue(comparison.rows[0][0].text.hasSuffix("*"))
            } else if clause.contains("BOTH") {
                XCTAssertTrue(comparison.headers.contains("R² обучения (%)"))
            }
        }
    }

    func testBRTREEChangesAutomaticValidationAfterTwoThousandObservations() throws {
        for (count, expected) in [(2000, "Кросс-валидация · 5 блоков"), (2001, "Тестовая выборка")] {
            let x = (0..<count).map { Cell.number(Double($0 % 8)) }
            let sheet = Worksheet(id: 1, name: "Automatic validation", rowCount: count, columns: [
                .init(id: "C1", name: "Response", kind: .numeric, values: x),
                .init(id: "C2", name: "Predictor", kind: .numeric, values: x),
            ])
            let result = try SessionCommands.execute("""
                BRTREE;
                  RESPONSE C1;
                  CONTINUOUS C2;
                  NTREE 1;
                  SSAMPLE C3.
                """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let method = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.title == "Метод" })
            XCTAssertEqual(method.rows.first { $0.first?.text == "Валидация" }?.last?.text, expected, "\(count) observations")
            let assignments = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C3" })
            XCTAssertEqual(assignments.values.count, count)
            XCTAssertEqual(Set(assignments.values).count, count == 2000 ? 5 : 2)
        }
    }

    func testBRTREEKeepsAllTreesWithoutValidationWhenTrainingErrorDoesNotImprove() throws {
        let y: [Cell] = [0, 1, 2, 3, 4, 5, 6, 7].map { .number(Double($0)) }
        let sheet = Worksheet(id: 1, name: "Without validation", rowCount: y.count, columns: [
            .init(id: "C1", name: "Response", kind: .numeric, values: y),
            .init(id: "C2", name: "Constant predictor", kind: .numeric, values: y.map { _ in .number(1) }),
        ])
        let result = try SessionCommands.execute("""
            BRTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              NTEST;
              NTREE 3;
              SUBSAMPLE 1;
              SBRTREE.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let model = try XCTUnwrap(report.storedTreeNetRegression)
        XCTAssertEqual(model.trees.count, 3)
        let summary = try XCTUnwrap(report.minitabTables?.first { $0.title == "Сводка модели" })
        XCTAssertEqual(summary.rows.first { $0.first?.text == "Оптимальное число деревьев" }?[1].number, 3)
    }

    func testBRTREECanSelectANumericMissingValueSplitByItsCutGain() throws {
        let y = [0.0, 0, 0, 0, 8, 8, 8, 8, 10, 10, 10, 10, 0, 0, 0]
        let primary: [Cell] = [0, 0, 0, 0, 1, 1, 1, 1].map { Cell.number($0) }
            + [.missing, .missing, .missing, .missing, .number(0.25), .missing, .number(-1)]
        let secondary = [0.0, 0, 0, 0, 0, 1, 1, 1, 0, 1, 1, 1, 1, 1, 1]
        let testGroup = Array(repeating: Cell.number(0), count: 12) + Array(repeating: Cell.number(1), count: 3)
        let sheet = Worksheet(id: 1, name: "Numeric missing split", rowCount: y.count, columns: [
            .init(id: "C1", name: "Response", kind: .numeric, values: y.map(Cell.number)),
            .init(id: "C2", name: "Incomplete", kind: .numeric, values: primary),
            .init(id: "C3", name: "Complete", kind: .numeric, values: secondary.map(Cell.number)),
            .init(id: "C4", name: "Held out", kind: .numeric, values: testGroup),
        ])
        let result = try SessionCommands.execute("""
            BRTREE;
              RESPONSE C1;
              CONTINUOUS C2 C3;
              TEST C4 1;
              NTREE 1;
              MAXNODE 2;
              LRATE 0.5;
              SUBSAMPLE 1;
              SFIT C5.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let fitted = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C5" })
        let expected = [5.0, 5, 5, 5, 5, 5, 5, 5, 8, 8, 8, 8, 5, 8, 5]
        XCTAssertEqual(fitted.values.count, expected.count)
        for (actual, reference) in zip(fitted.values, expected) {
            XCTAssertEqual(try XCTUnwrap(actual.number), reference, accuracy: 1e-12)
        }
    }

    func testBRTREEAppliesNativeLeafSizeRules() throws {
        let cases: [(left: Int, right: Int, categorical: Bool, requested: Int, minimum: Int, splits: Bool)] = [
            (3, 3, false, 3, 3, false),
            (4, 4, false, 99, 3, true),
            (4, 8, false, 4, 4, false),
            (1, 5, true, 3, 3, true),
        ]
        for scenario in cases {
            let observations = scenario.left + scenario.right
            let y = Array(repeating: Cell.number(0), count: scenario.left)
                + Array(repeating: Cell.number(12), count: scenario.right)
            let x = scenario.categorical ? y.map { Cell.text($0.text) } : y
            let sheet = Worksheet(id: 1, name: "Leaf size", rowCount: observations, columns: [
                .init(id: "C1", name: "Response", kind: .numeric, values: y),
                .init(id: "C2", name: "Predictor", kind: scenario.categorical ? .text : .numeric, values: x),
            ])
            let result = try SessionCommands.execute("""
                BRTREE;
                  RESPONSE C1;
                  \(scenario.categorical ? "CATEGORICAL" : "CONTINUOUS") C2;
                  NTEST;
                  NTREE 1;
                  MAXNODE 2;
                  NOTERMINAL \(scenario.requested);
                  LRATE 0.5;
                  SUBSAMPLE 1;
                  SFIT C3.
                """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let fitted = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C3" })
            let mean = 12 * Double(scenario.right) / Double(observations)
            for (row, value) in fitted.values.enumerated() {
                let estimate = scenario.splits ? (mean + (row < scenario.left ? 0 : 12)) / 2 : mean
                XCTAssertEqual(try XCTUnwrap(value.number), estimate, accuracy: 1e-12, "\(scenario), row \(row)")
            }
            let method = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.title == "Метод" })
            XCTAssertEqual(method.rows.first { $0.first?.text == "Минимальный размер конечного узла" }?.last?.text,
                           String(scenario.minimum))
        }
    }

    func testBRTREESelectsTheStrongerOfNearlyTiedPredictors() throws {
        let y = [0.0, 0, 0, 0, 4 - 1e-7, 4 + 1e-7, 8, 8, 8, 8]
        let weak = [0.0, 0, 0, 0, 1, 0, 1, 1, 1, 1]
        let strong = [0.0, 0, 0, 0, 0, 1, 1, 1, 1, 1]
        let sheet = Worksheet(id: 1, name: "Close split gains", rowCount: y.count, columns: [
            .init(id: "C1", name: "Response", kind: .numeric, values: y.map(Cell.number)),
            .init(id: "C2", name: "Weaker", kind: .numeric, values: weak.map(Cell.number)),
            .init(id: "C3", name: "Stronger", kind: .numeric, values: strong.map(Cell.number)),
        ])
        let result = try SessionCommands.execute("""
            BRTREE;
              RESPONSE C1;
              CONTINUOUS C2 C3;
              NTEST;
              NTREE 1;
              MAXNODE 2;
              LRATE 0.5;
              SUBSAMPLE 1;
              SFIT C4.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let fitted = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C4" })
        XCTAssertEqual(try XCTUnwrap(fitted.values[4].number), 2.4 - 1e-8, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(fitted.values[5].number), 5.6 + 1e-8, accuracy: 1e-12)
    }

    func testBRTREEUsesWeightedBranchForUnseenAndMissingCategories() throws {
        for (leftWeight, expected) in [(1.0, 6.0), (2.0, 4.0 / 3.0)] {
            let y = [0.0, 0, 0, 0, 8, 8, 8, 8, 2, 2]
            let x = ["A", "A", "A", "A", "B", "B", "B", "B", "C"].map(Cell.text) + [.missing]
            let weights = Array(repeating: leftWeight, count: 4) + Array(repeating: 1.0, count: 6)
            let testIDs = Array(repeating: 0.0, count: 8) + [1, 1]
            let sheet = Worksheet(id: 1, name: "Unseen level", rowCount: y.count, columns: [
                .init(id: "C1", name: "Response", kind: .numeric, values: y.map(Cell.number)),
                .init(id: "C2", name: "Category", kind: .text, values: x),
                .init(id: "C3", name: "Test", kind: .numeric, values: testIDs.map(Cell.number)),
                .init(id: "C4", name: "Weight", kind: .numeric, values: weights.map(Cell.number)),
            ])
            let result = try SessionCommands.execute("""
                BRTREE;
                  RESPONSE C1;
                  CATEGORICAL C2;
                  TEST C3 1;
                  WEIGHT C4;
                  NTREE 1;
                  MAXNODE 2;
                  LRATE 0.5;
                  SUBSAMPLE 1;
                  SFIT C5.
                """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let fitted = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C5" })
            for value in fitted.values.suffix(2) {
                XCTAssertEqual(try XCTUnwrap(value.number), expected, accuracy: 1e-12)
            }
        }
    }

    func testBRTREECanSplitOnMissingCategoricalTrainingValues() throws {
        let x = Array(repeating: Cell.text("A"), count: 4) + Array(repeating: Cell.text("B"), count: 4)
            + Array(repeating: Cell.missing, count: 4)
        let y = [0.0, 0, 0, 0, 4, 4, 4, 4, 20, 20, 20, 20]
        let sheet = Worksheet(id: 1, name: "Missing level", rowCount: x.count, columns: [
            .init(id: "C1", name: "Response", kind: .numeric, values: y.map(Cell.number)),
            .init(id: "C2", name: "Category", kind: .text, values: x),
        ])
        let result = try SessionCommands.execute("""
            BRTREE;
              RESPONSE C1;
              CATEGORICAL C2;
              NTEST;
              NTREE 1;
              MAXNODE 2;
              LRATE 0.5;
              SUBSAMPLE 1;
              SFIT C3.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let fitted = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C3" })
        XCTAssertEqual(fitted.values.count, x.count)
        for (row, value) in fitted.values.enumerated() {
            XCTAssertEqual(try XCTUnwrap(value.number), row < 8 ? 5 : 14, accuracy: 1e-12)
        }
    }

    func testBRTREEScoresHoldoutAtAndNearNumericCutoff() throws {
        let columns: [[Double]] = [
            [0, 0, 0, 0, 8, 8, 8, 8, 0, 8, 8],
            [0, 0, 0, 0, 2, 2, 2, 2, 1 - 1e-6, 1 - 5e-14, 1],
            [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1],
        ]
        let sheet = Worksheet(id: 1, name: "Numeric cutoff", rowCount: columns[0].count, columns: columns.enumerated().map {
            Column(id: "C\($0.offset + 1)", name: "C\($0.offset + 1)", kind: .numeric, values: $0.element.map(Cell.number))
        })
        let result = try SessionCommands.execute("""
            BRTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              TEST C3 1;
              NTREE 1;
              MAXNODE 2;
              LRATE 0.5;
              SUBSAMPLE 1;
              SFIT C4.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let fitted = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C4" })
        XCTAssertEqual(fitted.values, [2, 2, 2, 2, 6, 6, 6, 6, 2, 6, 6].map(Cell.number))
    }

    func testBRTREEChoosesHigherNumericCutoffAtAGainTie() throws {
        let x = [0.0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2]
        for (difference, leftCount) in [(0.0, 8), (1e-8, 4)] {
            let y = Array(repeating: -difference, count: 4) + [12, 12, 12, 12, 0, 0, 0, 0]
            let sheet = Worksheet(id: 1, name: "Tied cutoffs", rowCount: x.count, columns: [
                .init(id: "C1", name: "Response", kind: .numeric, values: y.map(Cell.number)),
                .init(id: "C2", name: "Predictor", kind: .numeric, values: x.map(Cell.number)),
            ])
            let result = try SessionCommands.execute("""
                BRTREE;
                  RESPONSE C1;
                  CONTINUOUS C2;
                  NTEST;
                  NTREE 1;
                  MAXNODE 2;
                  LRATE 0.5;
                  SUBSAMPLE 1;
                  SFIT C3.
                """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let fitted = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C3" }).values
            XCTAssertNotEqual(fitted.first, fitted.last)
            XCTAssertEqual(fitted.firstIndex { $0 != fitted.first }, leftCount)
        }
    }

    func testBRTREESamplesPredictorsWithNativeBoostingSeed() throws {
        let y = [0.0, 0, 0, 0, 8, 8, 8, 8]
        let mixed = [0.0, 0, 0, 1, 0, 1, 1, 1]
        let columns = [y, mixed, [0.0, 0, 1, 1, 0, 0, 1, 1], [0.0, 1, 0, 1, 0, 1, 0, 1],
                       [0.0, 0, 0, 0, 1, 1, 1, 1]]
        let sheet = Worksheet(id: 1, name: "Predictors", rowCount: y.count, columns: columns.enumerated().map {
            Column(id: "C\($0.offset + 1)", name: "C\($0.offset + 1)", kind: .numeric, values: $0.element.map(Cell.number))
        })
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        func run(_ percentage: Int, trees: Int = 1) throws -> SessionCommands.Result {
            try SessionCommands.execute("""
                BRTREE;
                  RESPONSE C1;
                  CONTINUOUS C2-C5;
                  NTEST;
                  NTREE \(trees);
                  MAXNODE 2;
                  LRATE 0.5;
                  SUBSAMPLE 1;
                  BRANDOMIZE 12345;
                  NPRED \(percentage);
                  SFIT C6.
                """, workbook: workbook, sheetID: sheet.id)
        }
        for (percentage, trees, expected) in [
            (1, 1, [3.0, 3, 3, 5, 3, 5, 5, 5]),
            (25, 1, [3.0, 3, 3, 5, 3, 5, 5, 5]),
            (25, 3, [1.1875, 1.1875, 1.1875, 3.3125, 4.6875, 6.8125, 6.8125, 6.8125]),
            (0, 1, [2.0, 2, 2, 2, 6, 6, 6, 6]),
            (100, 1, [2.0, 2, 2, 2, 6, 6, 6, 6]),
        ] {
            let result = try run(percentage, trees: trees)
            XCTAssertNil(result.issue)
            let fitted = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C6" })
            XCTAssertEqual(fitted.values, expected.map(Cell.number))
        }
        XCTAssertNotNil(try run(-1).issue)
        XCTAssertNotNil(try run(101).issue)
    }

    func testBRTREERandomFoldsAndSubsamplingMatchNativeTreeNet() throws {
        let responses = [13.0, 17, 15, 2, 4, 11, 9, 8, 4, 0, 20, 18, 2, 20]
        let sheet = Worksheet(id: 1, name: "Folds", rowCount: responses.count, columns: [
            .init(id: "C1", name: "Response", kind: .numeric, values: responses.map(Cell.number)),
            .init(id: "C2", name: "Predictor", kind: .numeric,
                  values: Array(repeating: .number(1), count: responses.count)),
        ])
        let result = try SessionCommands.execute("""
            BRTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              CVTEST 3;
              NTREE 1;
              LRATE 0.5;
              SUBSAMPLE 0.5;
              BRANDOMIZE 12345;
              SSAMPLE C3;
              SFIT C4.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let folds = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C3" })
        XCTAssertEqual(folds.values, [1.0, 2, 3, 2, 2, 2, 1, 1, 3, 1, 3, 2, 3, 1].map(Cell.number))
        let fitted = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C4" })
        for value in fitted.values {
            XCTAssertEqual(try XCTUnwrap(value.number), 73.0 / 7, accuracy: 1e-12)
        }
        let summary = try XCTUnwrap(result.reports.first?.minitabTables?.first { $0.title == "Сводка модели" })
        let mad = try XCTUnwrap(summary.rows.first { $0.first?.text == "MAD" }?[2].number)
        XCTAssertEqual(mad, 6.046428571428572, accuracy: 1e-12)
        let scatter = try XCTUnwrap(result.reports.first?.minitabGraphs?.compactMap(\.xy).first { !$0.connected })
        let validation = try XCTUnwrap(scatter.series.last)
        XCTAssertEqual(validation.points.map(\.x), responses)
        let validationMAD = validation.points.map { abs($0.x - $0.y) }.reduce(0, +) / Double(responses.count)
        XCTAssertEqual(validationMAD, mad, accuracy: 1e-12)
    }

    func testBRTREELADInitialFitInterpolatesAcrossZeroWeightRows() throws {
        let y = [8.75, 17, 15, 2, 4, 11, 9, 8, 4, 0, 20, 18, 2, 20]
        let sheet = Worksheet(id: 1, name: "Weighted median rank", rowCount: y.count, columns: [
            .init(id: "C1", name: "Response", kind: .numeric, values: y.map(Cell.number)),
            .init(id: "C2", name: "Predictor", kind: .numeric, values: Array(repeating: .number(1), count: y.count)),
        ])
        let result = try SessionCommands.execute("""
            BRTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              NTEST;
              LAD;
              NTREE 1;
              LRATE 0.5;
              SUBSAMPLE 0.5;
              BRANDOMIZE 12345;
              SFIT C3.
            """, workbook: Workbook(name: sheet.name, sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let fitted = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C3" })
        for value in fitted.values {
            XCTAssertEqual(try XCTUnwrap(value.number), 8.6875, accuracy: 1e-12)
        }
    }

    func testBRTREEFitsRobustLossesThroughSessionCommands() throws {
        let responses = [1.0, 2, 2, 3, 9, 12, 12, 60]
        let sheet = Worksheet(id: 1, name: "Outlier", rowCount: responses.count, columns: [
            .init(id: "C1", name: "Response", kind: .numeric, values: responses.map(Cell.number)),
            .init(id: "C2", name: "Group", kind: .numeric, values: [0, 0, 0, 0, 1, 1, 1, 1].map(Cell.number)),
        ])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let cases: [(String, Double, String)] = [
            ("LAD", 7.5, "MAD по числу деревьев"),
            ("HUBER 0.75", 8.25, "R² по числу деревьев"),
        ]
        for (loss, secondGroup, curve) in cases {
            let result = try SessionCommands.execute("""
                BRTREE;
                  RESPONSE C1;
                  CATEGORICAL C2;
                  NTEST;
                  \(loss);
                  NTREE 1;
                  MAXNODE 2;
                  LRATE 0.5;
                  SUBSAMPLE 1;
                  SFIT C3.
                """, workbook: workbook, sheetID: sheet.id)
            XCTAssertNil(result.issue)
            let fitted = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C3" })
            XCTAssertEqual(fitted.values.map(\.number), [2.5, 2.5, 2.5, 2.5] + Array(repeating: secondGroup, count: 4))
            XCTAssertTrue(result.reports.first?.minitabTables?.contains { $0.title == curve } == true)
        }
    }

    func testSubsamplingMatchesFourConsecutiveDrawsFromNativeEngine() throws {
        var sampler = TreeNetRegression.Subsampling(seed: 12_345)
        let expected = [[2, 3, 7, 8], [1, 2, 6, 7], [1, 3, 5, 7], [1, 2, 4, 7]]
        for sample in expected {
            XCTAssertEqual(try sampler.select(Array(1...8), fraction: 0.5, cancellation: {}), sample)
        }
        sampler = TreeNetRegression.Subsampling(seed: 12_345, predictorOrder: Array(1...4))
        for (rows, predictor) in [([2, 3, 7, 8], 4), ([1, 5, 6, 8], 4), ([3, 5, 7, 8], 2)] {
            XCTAssertEqual(try sampler.select(Array(1...8), fraction: 0.5, cancellation: {}), rows)
            XCTAssertEqual(sampler.selectPredictors(1), [predictor])
        }
    }

    func testBRTREEPairedPartialDependenceCentersOnlyObservedCombinations() throws {
        let rows = Array(repeating: "0,0,0,1", count: 5) + Array(repeating: "4,1,0,2", count: 5)
            + Array(repeating: "8,0,1,3", count: 5)
        let csv = (["Response,A,B,Weight"] + rows).joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Paired partial dependence")
        let result = try SessionCommands.execute("""
            BRTREE;
              RESPONSE C1;
              CONTINUOUS C2 C3;
              WEIGHT C4;
              NTEST;
              NTREE 1;
              MAXNODE 4;
              LRATE 0.5;
              SUBSAMPLE 1;
              NODEFAULT;
              GTPART 1 1;
              SURFACE;
              GCONTOUR;
              SBRTREE.
            """, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(ContourPlot.plots(in: tables).count, 1)
        XCTAssertEqual(ScatterPlot3D.plots(in: tables).count, 1)
        let points = try XCTUnwrap(tables.first { $0.section == "TreeNet · Пары предикторов" })
        XCTAssertEqual(points.rows.count, 3)
        let x = try XCTUnwrap(points.headers.firstIndex(of: "A"))
        let y = try XCTUnwrap(points.headers.firstIndex(of: "B"))
        for (a, b, value) in [(0.0, 0.0, -8.0 / 3), (1, 0, -2.0 / 3), (0, 1, 4.0 / 3)] {
            let entry = try XCTUnwrap(points.rows.first { $0[x].number == a && $0[y].number == b })
            XCTAssertEqual(try XCTUnwrap(entry[2].number), value, accuracy: 1e-12)
        }
    }

    func testBRTREEPartialDependenceUsesBranchMassAndWeightedCentering() throws {
        let book = try DelimitedWorkbook.read(Data("""
            Response,A,B,Weight
            \((Array(repeating: "0,0,0,1", count: 5) + Array(repeating: "4,1,0,2", count: 5)
                + Array(repeating: "8,0,1,3", count: 5) + Array(repeating: "12,1,1,6", count: 5)).joined(separator: "\n"))
            """.utf8), name: "Partial dependence")
        let command = """
            BRTREE;
              RESPONSE C1;
              CONTINUOUS C2 C3;
              WEIGHT C4;
              NTEST;
              NTREE 1;
              MAXNODE 4;
              LRATE 0.5;
              SUBSAMPLE 1;
              NODEFAULT;
              GOPART 2 2;
              SBRTREE.
            """
        let run = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(run.issue)
        let report = try XCTUnwrap(run.reports.first)
        let uncentered = try XCTUnwrap(report.minitabGraphs?.compactMap(\.xy).first { $0.xAxis == "A" })
        XCTAssertEqual(uncentered.series[0].points.map(\.x), [0, 1])
        XCTAssertEqual(uncentered.series[0].points[0].y, 22.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(uncentered.series[0].points[1].y, 28.0 / 3, accuracy: 1e-12)
        let centered = try SessionCommands.execute(command.replacingOccurrences(of: "GOPART 2 2", with: "GOPART 2 1"),
                                                   workbook: book, sheetID: book.sheets[0].id)
        let points = try XCTUnwrap(centered.reports.first?.minitabGraphs?.compactMap(\.xy)
            .first { $0.xAxis == "A" }?.series.first?.points)
        XCTAssertEqual(points[0].y, -4.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(points[1].y, 2.0 / 3, accuracy: 1e-12)

        let project = SigmaProject(workbook: run.workbook, runs: run.reports)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: path) }
        try MinitabProjectWriting.encode(project).write(to: path)
        for restored in [try SigmaProject.decode(project.encode()), try WorkbookReading.openProject(path)] {
            let stored = try XCTUnwrap(restored.runs.first)
            let sheet = try XCTUnwrap(restored.workbook.sheets.first)
            let extra = try TreeNetRegression.partialDependence(of: stored, predictorID: "C2", in: sheet, centered: false)
            XCTAssertEqual(extra.minitabGraphs?.first?.xy, uncentered)
        }

        let categorical = command.replacingOccurrences(of: "CONTINUOUS C2 C3;", with: "CONTINUOUS C3;\n  CATEGORICAL C2;")
        let typed = try SessionCommands.execute(categorical, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(typed.issue)
        let plot = try XCTUnwrap(typed.reports.first?.minitabGraphs?.compactMap { $0.individualValuePlots?.first }.first)
        let groups = try XCTUnwrap(plot.panels.first?.groups)
        XCTAssertEqual(groups.map(\.label), ["0", "1"])
        XCTAssertEqual(groups[0].values[0], 22.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(groups[1].values[0], 28.0 / 3, accuracy: 1e-12)
    }

    func testBRTREEImportanceMatchesNativeSquareRootNormalization() throws {
        let combinations = [(0, 0, 0), (0, 1, 4), (1, 0, 8), (1, 1, 12)]
        let rows = combinations.flatMap { a, b, response in Array(repeating: "\(response),\(a),\(b)", count: 5) }
        let csv = (["Response,A,B"] + rows).joined(separator: "\n")
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Importance")
        let result = try SessionCommands.execute("""
            BRTREE;
              RESPONSE C1;
              CONTINUOUS C2 C3;
              NTEST;
              NTREE 1;
              MAXNODE 4;
              LRATE 0.5;
              SUBSAMPLE 1;
              NODEFAULT;
              GIMPORTANCE.
            """, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let bars = try XCTUnwrap(result.reports.first?.minitabGraphs?.first?.bars)
        XCTAssertEqual(bars.categories, ["A", "B"])
        let values = try XCTUnwrap(bars.values.first)
        XCTAssertEqual(try XCTUnwrap(values[0]), 100, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(values[1]), 50, accuracy: 1e-12)
    }

    func testBRTREEGraphOptionsAndSelectedValidationFitsSurviveReopening() throws {
        let csv = """
            Response,Predictor,Validation
            0,0,0
            0,0,0
            0,0,0
            0,0,0
            8,2,0
            8,2,0
            8,2,0
            8,2,0
            8,0,1
            0,2,1
            """
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Tree diagnostics")
        let command = """
            BRTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              TEST C3 1;
              NTREE 3;
              MAXNODE 2;
              LRATE 0.5;
              SUBSAMPLE 1;
              NODEFAULT;
              GRSQ;
              GIMPORTANCE 0;
              GFIT;
              GRBOX;
              RTYPE 2.
            """
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(report.minitabTables, [])
        let graphs = try XCTUnwrap(report.minitabGraphs)
        XCTAssertEqual(graphs.count, 4)
        let history = try XCTUnwrap(graphs[0].xy)
        XCTAssertEqual(history.referenceX, 1)
        XCTAssertEqual(history.series.map { $0.points.count }, [3, 3])
        let importance = try XCTUnwrap(graphs[1].bars)
        XCTAssertEqual(importance.categories, ["Predictor"])
        XCTAssertEqual(importance.values, [[100]])
        let validation = try XCTUnwrap(graphs[2].xy?.series.last)
        XCTAssertEqual(validation.points.map(\.x), [8, 0])
        XCTAssertEqual(validation.points.map(\.y), [2, 6])
        let groups = try XCTUnwrap(graphs[3].boxplots?.first?.panels.first?.groups)
        XCTAssertEqual(groups.map(\.count), [4, 1])
        XCTAssertEqual(groups.map { $0.summary?.median }, [25, 75])
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()).runs.first?.minitabGraphs, graphs)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: path) }
        try MinitabProjectWriting.encode(project).write(to: path)
        let reopened = try WorkbookReading.openProject(path)
        XCTAssertEqual(reopened.runs.first?.minitabGraphs, graphs)

        let onlyHistory = command.replacingOccurrences(of: "GRSQ;\n  GIMPORTANCE 0;\n  GFIT;\n  GRBOX;\n  RTYPE 2.", with: "GRSQ.")
        let selected = try SessionCommands.execute(onlyHistory, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(selected.issue)
        XCTAssertEqual(selected.reports.first?.minitabGraphs, [graphs[0]])
    }

    func testBRPREDICTScoresOnlyTheValidationSelectedTrees() throws {
        let csv = """
            Response,Predictor,Validation
            0,0,0
            0,0,0
            0,0,0
            0,0,0
            8,2,0
            8,2,0
            8,2,0
            8,2,0
            8,0,1
            0,2,1
            """
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Tree selection")
        let result = try SessionCommands.execute("""
            BRTREE;
              RESPONSE C1;
              CONTINUOUS C2;
              TEST C3 1;
              NTREE 3;
              MAXNODE 2;
              LRATE 0.5;
              SUBSAMPLE 1;
              SFIT C4;
              SBRTREE.
            BRPREDICT 1;
              KPREDICTORS 0;
              KPREDICTORS 2.
            """, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let model = try XCTUnwrap(result.reports.first?.storedTreeNetRegression)
        XCTAssertEqual(model.trees.count, 1)
        let scores = try XCTUnwrap(result.reports.last?.minitabTables?.first?.rows)
        XCTAssertEqual(scores, [[.number(0), .number(2)], [.number(2), .number(6)]])
    }

    func testBRPREDICTUsesSavedWeightedEnsembleAfterReopening() throws {
        let data = """
            Response,Group,Weight
            1,A,1
            3,A,2
            2,A,1
            4,A,1
            9,B,1
            11,B,1
            10,B,1
            12,B,2
            """
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Boosting")
        let trained = try SessionCommands.execute("""
            BRTREE;
              RESPONSE C1;
              CATEGORICAL C2;
              WEIGHT C3;
              NTEST;
              NTREE 2;
              MAXNODE 2;
              LRATE 0.5;
              SUBSAMPLE 1;
              SBRTREE.
            """, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(trained.issue)
        let project = SigmaProject(workbook: trained.workbook, runs: trained.reports)
        let mpx = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: mpx) }
        try MinitabProjectWriting.encode(project).write(to: mpx)
        let reopened = [try SigmaProject.decode(project.encode()), try WorkbookReading.openProject(mpx)]
        let newSheet = Worksheet(id: 10, name: "New data", rowCount: 2, columns: [
            .init(id: "C1", name: "Group", kind: .text, values: [.text("B"), .text("A")]),
        ])
        let newBook = Workbook(name: "New data", sheets: [newSheet])
        for restored in reopened {
            let predicted = try SessionCommands.execute("""
                BRPREDICT 1;
                  CPREDICTORS C1;
                  TPREDICTION;
                  SFIT C2.
                BRPREDICT 1;
                  KPREDICTORS 'A';
                  KPREDICTORS 'B';
                  TPREDICTION.
                """, workbook: newBook, sheetID: newSheet.id, availableModels: restored.runs)
            XCTAssertNil(predicted.issue)
            let cells = try XCTUnwrap(predicted.worksheet.columns.first(where: { $0.id == "C2" })?.values)
            for (cell, expected) in zip(cells, [9.775, 3.625]) {
                XCTAssertEqual(try XCTUnwrap(cell.number), expected, accuracy: 1e-12)
            }
            let rows = try XCTUnwrap(predicted.reports.last?.minitabTables?.first?.rows)
            XCTAssertEqual(rows.count, 2)
            XCTAssertEqual(try XCTUnwrap(rows[0].last?.number), 3.625, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(rows[1].last?.number), 9.775, accuracy: 1e-12)
            let unknown = try SessionCommands.execute("""
                BRPREDICT 1;
                  KPREDICTORS 'Unknown'.
                """, workbook: newBook, sheetID: newSheet.id, availableModels: restored.runs)
            XCTAssertTrue(unknown.issue?.contains("Проверьте значение предиктора") == true)
        }
    }

    func testBRTREEFitsWeightedResidualTreesAndPreservesReportOnReopen() throws {
        let observed = [1.0, 3, 2, 4, 9, 11, 10, 12]
        let sheet = Worksheet(id: 1, name: "Boosting", rowCount: observed.count, columns: [
            Column(id: "C1", name: "Response", kind: .numeric, values: observed.map(Cell.number)),
            Column(id: "C2", name: "Group", kind: .text, values: (Array(repeating: "A", count: 4) + Array(repeating: "B", count: 4)).map(Cell.text)),
            Column(id: "C3", name: "Weight", kind: .numeric, values: [1.0, 2, 1, 1, 1, 1, 1, 2].map(Cell.number)),
        ])
        let result = try SessionCommands.execute("""
            BRTREE;
              RESPONSE C1;
              CATEGORICAL C2;
              WEIGHT C3;
              NTEST;
              NTREE 2;
              MAXNODE 2;
              LRATE 0.5;
              SUBSAMPLE 1;
              SFIT C4;
              SRESID C5.
            """, workbook: Workbook(name: "Boosting", sheets: [sheet]), sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let fitted = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C4" })
        let residuals = try XCTUnwrap(result.worksheet.columns.first { $0.id == "C5" })
        for row in observed.indices {
            let expected = row < 4 ? 3.625 : 9.775
            XCTAssertEqual(try XCTUnwrap(fitted.values[row].number), expected, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(residuals.values[row].number), observed[row] - expected, accuracy: 1e-12)
        }
        let original = SigmaProject(workbook: result.workbook, runs: result.reports)
        let project = try SigmaProject.decode(original.encode())
        let report = try XCTUnwrap(project.runs.first)
        XCTAssertEqual(report.minitabCommandLines?.first, "BRTREE;")
        XCTAssertTrue(report.minitabTables?.contains { $0.title == "Сводка модели" } == true)
        XCTAssertEqual(project.workbook.sheets[0].columns.first { $0.id == "C4" }?.values, fitted.values)
        let exchange = try WorkbookReading.readMinitab(MinitabProjectWriting.encode(original), isProject: true)
        XCTAssertEqual(exchange.sheets[0].columns.first { $0.id == "C4" }?.values, fitted.values)
    }
}
