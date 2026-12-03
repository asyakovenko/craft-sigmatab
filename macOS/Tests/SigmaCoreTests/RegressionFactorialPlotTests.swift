import XCTest
@testable import SigmaCore

final class RegressionFactorialPlotTests: XCTestCase {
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
