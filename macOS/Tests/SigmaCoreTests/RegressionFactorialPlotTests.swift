import XCTest
@testable import SigmaCore

final class RegressionFactorialPlotTests: XCTestCase {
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
        try MinitabProjectWriting.encode(.init(workbook:source.workbook,runs:source.runs+[run])).write(to:url)
        let reopened = try WorkbookReading.openProject(url)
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
