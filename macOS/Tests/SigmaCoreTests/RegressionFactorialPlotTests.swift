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
}
