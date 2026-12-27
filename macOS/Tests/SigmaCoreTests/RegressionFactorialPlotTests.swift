import XCTest
@testable import SigmaCore

final class RegressionFactorialPlotTests: XCTestCase {
    func testDefinitiveScreeningFactorialPlotsUseSavedAndNewModels() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_DSD_SAMPLES"]
        else { throw XCTSkip("Minitab definitive screening samples are not available") }
        let root = URL(fileURLWithPath: folder)
        let original = try WorkbookReading.openProject(root.appending(path: "ultrasonic_cleaner_model.MWX"))
        let data = try WorkbookReading.openProject(root.appending(path: "ultrasonic_cleaner.MWX"))
        let sheet = try XCTUnwrap(data.workbook.sheets.first)
        let screening = try XCTUnwrap(original.runs.first { $0.definitiveScreening == true })
        XCTAssertNil(FactorialEffectsPlot.RegressionFamily.responseSurface.model(in: screening))

        let command = """
            FACPLOT "definitive_screening_model|1";
              FACTORS C5 C7 C9 C11;
              FULL.
            """
        let imported = try SessionCommands.execute(command, workbook: original.workbook, sheetID: sheet.id, availableModels: original.runs)
        XCTAssertNil(imported.issue, imported.issue ?? "")
        let panels = try XCTUnwrap(imported.reports.first?.minitabTables)
        XCTAssertEqual(panels.map(\.title), ["Train", "Burst", "Center", "Sweep", "Burst × Center", "Center × Burst"])
        let train = panels[0].rows
        let sweep = panels[3].rows
        let burst = panels[4].rows
        XCTAssertEqual(sweep.count, 101)
        XCTAssertEqual(burst.count, 4)
        for (row, expected) in zip(train, [564.7148754915, 669.5291612058]) {
            XCTAssertEqual(try XCTUnwrap(row[2].number), expected, accuracy: 1e-8)
        }
        for (index, expected) in [(0, 663.6809960682), (50, 617.1220183486), (100, 669.3667103539)] {
            XCTAssertEqual(try XCTUnwrap(sweep[index][2].number), expected, accuracy: 1e-8)
        }
        for (row, expected) in zip(burst, [635.4907601573, 603.4675622543, 581.5104193971, 648.0193315858]) {
            XCTAssertEqual(try XCTUnwrap(row[2].number), expected, accuracy: 1e-8)
        }

        let fitted = try SessionCommands.execute("""
            SCREEN;
              RESPONSE C12;
              TERMS C5 C7 C8 C9 C11 C11*C11 C7*C9.
            \(command)
            """, workbook: data.workbook, sheetID: sheet.id)
        XCTAssertNil(fitted.issue, fitted.issue ?? "")
        let refitted = try XCTUnwrap(fitted.reports.last?.minitabTables)
        XCTAssertEqual(refitted.map(\.title), panels.map(\.title))
        for (panel, reference) in zip(refitted, panels) {
            XCTAssertEqual(panel.rows.count, reference.rows.count)
            for (row, expected) in zip(panel.rows, reference.rows) {
                XCTAssertEqual(Array(row.prefix(2)), Array(expected.prefix(2)))
                XCTAssertEqual(try XCTUnwrap(row[2].number), try XCTUnwrap(expected[2].number), accuracy: 1e-8)
            }
        }

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(.init(workbook: imported.workbook, runs: original.runs + imported.reports)).write(to: file)
        let restored = try WorkbookReading.openProject(file)
        XCTAssertEqual(restored.runs.last?.minitabTables?.filter(FactorialEffectsPlot.isPlotTable), panels)
        let repeated = try SessionCommands.execute(command.replacingOccurrences(of: "\"definitive_screening_model|1\"", with: "C12"),
                                                   workbook: restored.workbook, sheetID: sheet.id, availableModels: restored.runs)
        XCTAssertNil(repeated.issue, repeated.issue ?? "")
        XCTAssertEqual(repeated.reports.first?.minitabTables, panels)
    }

    func testBinaryDefinitiveScreeningFactorialPlotsUseEventProbabilities() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_BINARY_DSD_SAMPLES"]
        else { throw XCTSkip("Minitab binary definitive screening samples are not available") }
        let root = URL(fileURLWithPath: folder)
        let source = try WorkbookReading.openProject(root.appending(path: "PretzelColor.MWX"))
        let script = try String(contentsOf: root.appending(path: "Pretzel-Color.mtb"), encoding: .utf8)
        let command = """
            FACPLOT "definitive_screening_model|1";
              FACTORS C9 C12;
              GINT.
            """
        let outcome = try SessionCommands.execute(script + "\n" + command, workbook: source.workbook, sheetID: 0)
        XCTAssertNil(outcome.issue, outcome.issue ?? "")
        let panel = try XCTUnwrap(outcome.reports.last?.minitabTables?.first)
        XCTAssertEqual(panel.headers[2], "Вероятность события")
        let model = try XCTUnwrap(outcome.reports.first?.binaryFactorialAnalysis?.predictionModel)
        let sheet = try XCTUnwrap(outcome.workbook.sheets.first)
        let legend = try XCTUnwrap(sheet.columns.first { $0.id == "C12" })
        let low = try XCTUnwrap(legend.values.compactMap(\.number).min())
        let high = try XCTUnwrap(legend.values.compactMap(\.number).max())
        XCTAssertEqual(Set(panel.rows.map { $0[1].text }), Set([Cell.number(low).text, Cell.number(high).text]))
        for row in panel.rows {
            let x = try XCTUnwrap(row[0].number)
            let y = try XCTUnwrap(Double(row[1].text))
            let expected = try model.predict([.number(x), .number(y)]).probability
            XCTAssertEqual(try XCTUnwrap(row[2].number), expected, accuracy: 1e-9)
        }

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        try MinitabProjectWriting.encode(project).write(to: file)
        let restored = try WorkbookReading.openProject(file)
        XCTAssertEqual(restored.runs.last?.minitabTables?.filter(FactorialEffectsPlot.isPlotTable), [panel])
        let repeated = try SessionCommands.execute(command, workbook: restored.workbook, sheetID: sheet.id,
                                                   availableModels: restored.runs)
        XCTAssertNil(repeated.issue, repeated.issue ?? "")
        XCTAssertEqual(repeated.reports.first?.minitabTables, [panel])

        let data = try WorkbookReading.read(file)
        XCTAssertEqual(data.sheets.first?.columns.map(\.values), sheet.columns.map(\.values))
    }

    func testResponseSurfaceFactorialPlotsUseNaturalAxesAndFittedCurves() throws {
        guard let samples = ProcessInfo.processInfo.environment["MINITAB_RESPONSE_SURFACE_SAMPLES"],
              let exports = ProcessInfo.processInfo.environment["MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES"]
        else { throw XCTSkip("Minitab response surface samples are not available") }
        let data = try WorkbookReading.openProject(URL(fileURLWithPath: samples).appendingPathComponent("SealStrength.MWX"))
        let sheet = try XCTUnwrap(data.workbook.sheets.first)
        let fitted = try SessionCommands.execute("""
        RSREG;
          RESPONSE C9;
          FACTOR C5-C8;
          INUNIT 1.
        FACPLOT C9;
          FACTORS C5 C6.
        """, workbook: data.workbook, sheetID: sheet.id)
        XCTAssertNil(fitted.issue, fitted.issue ?? "")
        let tables = try XCTUnwrap(fitted.reports.last?.minitabTables)
        let temperature = try XCTUnwrap(tables.first { $0.title == "HotBarT" })
        XCTAssertEqual(temperature.rows.count, 101)
        for (index, x, expected) in [(0, 125.0, 14.4258333333), (50, 175.0, 28.4428571429), (100, 225.0, 21.1652333333)] {
            XCTAssertEqual(temperature.rows[index][0], .number(x))
            XCTAssertEqual(try XCTUnwrap(temperature.rows[index][2].number), expected, accuracy: 1e-8)
        }
        let interaction = try XCTUnwrap(tables.first { $0.title == "HotBarT × DwelTime" })
        XCTAssertEqual(interaction.rows.count, 202)
        XCTAssertEqual(try XCTUnwrap(interaction.rows.first?[2].number), -15.2879571429, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(interaction.rows.last?[2].number), -15.4255238095, accuracy: 1e-8)

        let native = try WorkbookReading.openProject(URL(fileURLWithPath: exports).appendingPathComponent("SealStrength_model.MWX"))
        let importedSheet = try XCTUnwrap(native.workbook.sheets.first)
        let imported = try SessionCommands.execute("""
        FACPLOT 'Strength';
          FACTORS C5 C6;
          GMAIN.
        """, workbook: native.workbook, sheetID: importedSheet.id, availableModels: native.runs)
        XCTAssertNil(imported.issue, imported.issue ?? "")
        let importedPanel = try XCTUnwrap(imported.reports.first?.minitabTables?.first)
        let strength = try XCTUnwrap(native.runs.first { $0.inputs.first == "Strength" }?.storedResponseSurface)
        let expected = try strength.predict([.number(175), .number(0.75), .number(100)]).value
        XCTAssertEqual(try XCTUnwrap(importedPanel.rows[50][2].number), expected, accuracy: 1e-8)
    }

    func testBinarySurfaceAllTermsUsesObservedEventsPerTrialForMissingInteraction() throws {
        guard let exports = ProcessInfo.processInfo.environment["MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES"]
        else { throw XCTSkip("Minitab response surface samples are not available") }
        var book = try WorkbookReading.read(URL(fileURLWithPath: exports).appendingPathComponent("TraySeal.MWX"))
        var sheet = try XCTUnwrap(book.sheets.first)
        let indexes = try ["C5", "C6", "C8", "C9"].map { id in try XCTUnwrap(sheet.columns.firstIndex { $0.id == id }) }
        let rows = (0..<sheet.rowCount).filter { row in
            sheet.columns[indexes[0]].values[row] == .number(2.5) && sheet.columns[indexes[1]].values[row] == .number(245)
        }
        XCTAssertGreaterThan(rows.count, 1)
        let first = try XCTUnwrap(rows.first)
        sheet.columns[indexes[3]].values[first] = .number(1_600)
        try book.replaceSheet(sheet)
        let expected = rows.compactMap { sheet.columns[indexes[2]].values[$0].number }.reduce(0, +)
                     / rows.compactMap { sheet.columns[indexes[3]].values[$0].number }.reduce(0, +)
        let output = try SessionCommands.execute("""
        BRSREG;
          RESPONSE C8 C9;
          FACTOR C5-C7;
          TERMS C5 C6 C7;
          LEVELS 1.5 3.5, 220 270, 50 65;
          INUNIT 1.
        FACPLOT C8;
          FACTORS C5 C6;
          GINT;
          GALL;
          TITLE "Observed event rate".
        """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue, output.issue ?? "")
        let report = try XCTUnwrap(output.reports.last)
        XCTAssertEqual(report.title, "Observed event rate")
        let plot = try XCTUnwrap(report.minitabTables?.first)
        XCTAssertEqual(plot.section, "FACPLOT · Средние по данным")
        XCTAssertEqual(plot.headers[2], "Доля событий")
        let center = try XCTUnwrap(plot.rows.first { $0[0] == .number(2.5) && $0[1] == .text(Cell.number(245).text) })
        XCTAssertEqual(try XCTUnwrap(center[2].number), expected, accuracy: 1e-12)
    }

    func testBinaryResponseSurfaceFactorialPlotsRestoreEventProbabilities() throws {
        guard let exports = ProcessInfo.processInfo.environment["MINITAB_RESPONSE_SURFACE_EXPORT_SAMPLES"]
        else { throw XCTSkip("Minitab response surface samples are not available") }
        let source = try WorkbookReading.openProject(URL(fileURLWithPath: exports).appendingPathComponent("TraySeal.MWX"))
        let sheet = try XCTUnwrap(source.workbook.sheets.first)
        let fitted = try SessionCommands.execute("""
        BRSREG;
          RESPONSE C8 C9;
          FACTOR C5-C7;
          LEVELS 1.5 3.5, 220 270, 50 65;
          INUNIT 1.
        FACPLOT "response_surface_model|1";
          FACTORS C5 C6;
          FULL.
        """, workbook: source.workbook, sheetID: sheet.id)
        XCTAssertNil(fitted.issue, fitted.issue ?? "")
        let report = try XCTUnwrap(fitted.reports.last)
        let panels = try XCTUnwrap(report.minitabTables)
        let main = try XCTUnwrap(panels.first { $0.title == "Time" })
        XCTAssertEqual(main.headers[2], "Вероятность события")
        XCTAssertEqual(main.rows.count, 101)
        XCTAssertEqual(try XCTUnwrap(main.rows[50][2].number), 0.8104166667, accuracy: 1e-9)
        let interaction = try XCTUnwrap(panels.first { $0.title == "Time × Temperature" })
        XCTAssertEqual(try XCTUnwrap(interaction.rows.first?[2].number), 0.6856417168, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(interaction.rows.last?[2].number), 0.9281082832, accuracy: 1e-9)
        XCTAssertTrue(panels.contains { $0.title == "Temperature × Time" })

        let project = SigmaProject(workbook: fitted.workbook, runs: fitted.reports)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let restored = try WorkbookReading.openProject(file)
        XCTAssertEqual(restored.runs.last?.minitabTables?.filter(FactorialEffectsPlot.isPlotTable), panels)
        let repeated = try SessionCommands.execute("""
        FACPLOT C8;
          FACTORS C5 C6;
          FULL.
        """, workbook: restored.workbook, sheetID: sheet.id, availableModels: restored.runs)
        XCTAssertNil(repeated.issue, repeated.issue ?? "")
        XCTAssertEqual(repeated.reports.first?.minitabTables, panels)
    }

    func testStoredGLMPlotsUseFittedMeansAndGALLUsesObservedMeansForMissingTerms() throws {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_GLM_SAMPLES"] else {
            throw XCTSkip("MINITAB_GLM_SAMPLES is not set")
        }
        let source = try WorkbookReading.openProject(URL(fileURLWithPath: folder).appendingPathComponent("SinteringTime.MWX"))
        let sheet = try XCTUnwrap(source.workbook.sheets.first)
        let fitted = try SessionCommands.execute("""
            FACPLOT "general_linear_model|1";
              FACTORS C1 C2;
              GMAIN;
              GINT;
              FULL.
            """, workbook: source.workbook, sheetID: sheet.id, availableModels: source.runs)
        XCTAssertNil(fitted.issue)
        let panels = try XCTUnwrap(fitted.reports.first?.minitabTables)
        XCTAssertEqual(panels.map(\.title), ["SinterTime", "MetalType", "SinterTime × MetalType", "MetalType × SinterTime"])
        let expected = [100.0, 150, 200].map { time in
            zip(sheet.columns[0].values, sheet.columns[2].values).compactMap { x, y in
                x.number == time ? y.number : nil
            }.reduce(0, +) / 9
        }
        for (actual, mean) in zip(panels[0].rows, expected) {
            XCTAssertEqual(try XCTUnwrap(actual[2].number), mean, accuracy: 1e-9)
        }

        let additive = try SessionCommands.execute("""
            GLM;
              RESPONSE C3;
              CATEGORICAL C1 C2;
              TERMS C1 C2.
            FACPLOT C3;
              FACTORS C1 C2;
              GMAIN;
              GINT;
              GALL.
            """, workbook: source.workbook, sheetID: sheet.id)
        XCTAssertNil(additive.issue)
        let report = try XCTUnwrap(additive.reports.last)
        let mixed = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(mixed.map(\.title), ["SinterTime", "MetalType", "SinterTime × MetalType"])
        XCTAssertTrue(mixed.allSatisfy(FactorialEffectsPlot.isPlotTable))
        XCTAssertEqual(mixed.last?.section, "FACPLOT · Средние по данным")
        let cell = sheet.columns[2].values.indices.compactMap { row in
            sheet.columns[0].values[row].number == 100 && sheet.columns[1].values[row].number == 1
                ? sheet.columns[2].values[row].number : nil
        }
        XCTAssertEqual(try XCTUnwrap(mixed.last?.rows.first?[2].number), cell.reduce(0, +) / Double(cell.count), accuracy: 1e-9)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(.init(workbook: additive.workbook, runs: additive.reports)).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.first { $0.title == report.title }?.minitabTables, mixed)
    }

    func testStoredThermalEnergyModelsAndReopenedPanels() throws {
        guard let dir = ProcessInfo.processInfo.environment["MINITAB_REGRESSION_SAMPLES"] else { throw XCTSkip("MINITAB_REGRESSION_SAMPLES") }
        let source = try WorkbookReading.openProject(URL(fileURLWithPath:dir).appendingPathComponent("ThermalEnergyTest.MWX"))
        let sheet = source.workbook.sheets[0]
        let result = try SessionCommands.execute("FACPLOT Insolation.",workbook:source.workbook,sheetID:sheet.id,availableModels:source.runs)
        XCTAssertNil(result.issue)
        let run = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(run.minitabTables)
        XCTAssertEqual(tables.compactMap(\.title),["East","South","North","East × South"])
        let expected = [[883.612344,688.507244],[731.062029,816.718842],[850.326911,599.678636],[1076.299439,496.971621,621.389323,949.163256]]
        for (table,values) in zip(tables,expected) {
            XCTAssertTrue(FactorialEffectsPlot.isPlotTable(table))
            XCTAssertEqual(table.rows.count,values.count)
            for (row,expected) in zip(table.rows,values) {
                XCTAssertNotNil(row[0].number)
                XCTAssertEqual(try XCTUnwrap(row[2].number),expected,accuracy:1e-6)
            }
        }
        let byIndex = try SessionCommands.execute("FACPLOT \"multiple_regression|2\".",workbook:source.workbook,sheetID:sheet.id,availableModels:source.runs)
        XCTAssertNil(byIndex.issue)
        XCTAssertEqual(byIndex.reports.first?.minitabTables,tables)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at:url) }
        let complete = SigmaProject(workbook: source.workbook, runs: source.runs + [run])
        XCTAssertEqual(try SigmaProject.decode(complete.encode()), complete)
        XCTAssertThrowsError(try MinitabProjectWriting.encode(complete)) {
            XCTAssertTrue($0 is MinitabWorksheetWriting.LinearModelExportError)
        }
        let reportOnly = SigmaProject(workbook: source.workbook, runs: [run])
        try MinitabProjectWriting.encode(reportOnly).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertTrue(reopened.runs.compactMap(\.storedLinearRegression).isEmpty)
        let copied = try XCTUnwrap(reopened.runs.first { $0.title == run.title }?.minitabTables)
        XCTAssertEqual(copied.filter(FactorialEffectsPlot.isPlotTable).map(\.rows),tables.map(\.rows))
    }

    func testGeneralizedFactorialPlotsUseFittedResponseScale() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let logistic = environment["MINITAB_LOGISTIC_SAMPLES"],
              let poisson = environment["MINITAB_POISSON_SAMPLES"] else {
            throw XCTSkip("Укажите MINITAB_LOGISTIC_SAMPLES и MINITAB_POISSON_SAMPLES.")
        }
        let credit = try WorkbookReading.openProject(URL(fileURLWithPath: logistic).appendingPathComponent("CreditSurvey.MWX"))
        let creditSheet = try XCTUnwrap(credit.workbook.sheets.first)
        let creditRun = try XCTUnwrap(credit.runs.firstIndex {
            FactorialEffectsPlot.RegressionFamily.binary.model(in: $0)?.responseIdentity.name == "American Express"
        })
        let binaryIndex = credit.runs.prefix(through: creditRun).filter {
            FactorialEffectsPlot.RegressionFamily.binary.model(in: $0) != nil
        }.count
        let binaryCode = """
        FACPLOT "binary_logistic_regression|\(binaryIndex)";
        FACTORS Cash 'Annual Income';
        GMAIN;
        GINT;
        FULL.
        """
        let probabilities = try SessionCommands.execute(binaryCode, workbook: credit.workbook,
                                                        sheetID: creditSheet.id, availableModels: credit.runs)
        XCTAssertNil(probabilities.issue)
        let binaryReport = try XCTUnwrap(probabilities.reports.first)
        let binaryTables = try XCTUnwrap(binaryReport.minitabTables)
        XCTAssertEqual(binaryTables.compactMap(\.title), ["Cash", "Annual Income", "Cash × Annual Income", "Annual Income × Cash"])
        XCTAssertEqual(binaryTables[0].headers[2], "Вероятность события")
        XCTAssertEqual(try XCTUnwrap(binaryTables[0].rows.first?[2].number), 0.489536938695, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(binaryTables[2].rows.first?[2].number), 0.000447488648407, accuracy: 1e-7)

        let resin = try WorkbookReading.openProject(URL(fileURLWithPath: poisson).appendingPathComponent("ResinDefects.MWX"))
        let resinSheet = try XCTUnwrap(resin.workbook.sheets.first)
        let counts = try SessionCommands.execute("FACPLOT 'Discoloration Defects'.", workbook: resin.workbook,
                                                 sheetID: resinSheet.id, availableModels: resin.runs)
        XCTAssertNil(counts.issue)
        let poissonReport = try XCTUnwrap(counts.reports.first)
        let poissonTables = try XCTUnwrap(poissonReport.minitabTables)
        let temperature = try XCTUnwrap(poissonTables.first { $0.title == "Temperature" })
        XCTAssertEqual(temperature.headers[2], "Ожидаемое число событий")
        XCTAssertEqual(try XCTUnwrap(temperature.rows.first?[2].number), 69.0523836944, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(temperature.rows.last?[2].number), 52.8958964838, accuracy: 1e-6)
        let screw = try XCTUnwrap(poissonTables.first { $0.title == "Size of Screw" })
        XCTAssertEqual(try XCTUnwrap(screw.rows.first { $0[0].text == "large" }?[2].number), 65.2927877259, accuracy: 1e-6)

        for (source, report) in [(credit, binaryReport), (resin, poissonReport)] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
            defer { try? FileManager.default.removeItem(at: url) }
            let project = SigmaProject(workbook: source.workbook, runs: source.runs + [report])
            try MinitabProjectWriting.encode(project).write(to: url)
            let reopened = try WorkbookReading.openProject(url)
            XCTAssertEqual(reopened.runs.count, project.runs.count)
            let saved = try XCTUnwrap(reopened.runs.first { $0.title == report.title })
            XCTAssertEqual(saved.minitabTables?.filter(FactorialEffectsPlot.isPlotTable), report.minitabTables)
        }
    }
}
