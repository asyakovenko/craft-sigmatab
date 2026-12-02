import XCTest
@testable import SigmaCore

final class SurfacePlot3DTests: XCTestCase {
    func testWireframeReportRetainsMeshAndProject() throws {
        let book = try DelimitedWorkbook.read(Data("Time,Temp,Quality\n24,350,1\n26,350,3\n24,375,4\n26,375,6".utf8), name: "Dinner")
        let sheet = book.sheets[0]
        let command = """
        SURFACEPLOT C3*C2*C1;
          WIREFRAME;
          SFIT;
            ECOLOR 64;
          SYMBOL;
          GSAVE "Wireframe.png";
            PNGC.
        """
        let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, book)
        XCTAssertEqual(result.graphExports.map(\.path), ["Wireframe.png"])
        let report = try XCTUnwrap(result.reports.first)
        XCTAssertEqual(report.minitabSourceColumns, ["C3", "C2", "C1"])
        let tables = try XCTUnwrap(report.minitabTables)
        let fitted = try XCTUnwrap(tables.first { $0.section == "SURFACEPLOT · Сетка" })
        XCTAssertEqual(fitted.rows, [
            [.missing, .number(24), .number(26)],
            [.number(350), .number(1), .number(3)],
            [.number(375), .number(4), .number(6)]
        ])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [report])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let plot = try XCTUnwrap(ScatterPlot3D.plots(in: reopened.runs.first?.minitabTables ?? []).first?.plot)
        XCTAssertEqual(plot.settings.surfaceStyle?.edgeColor, 64)
        XCTAssertEqual(plot.settings.surfaceStyle?.wireframe, true)
        XCTAssertEqual(plot.settings.symbols, true)
        XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
        XCTAssertEqual(reopened.runs.first?.minitabSourceColumns, report.minitabSourceColumns)
        XCTAssertEqual(reopened.workbook.sheets[0].columns.map(\.values), sheet.columns.map(\.values))
    }
}
