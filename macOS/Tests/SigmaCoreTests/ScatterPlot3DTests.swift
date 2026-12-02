import XCTest
@testable import SigmaCore

final class ScatterPlot3DTests: XCTestCase {
    func testSessionProjectsSelectedRowsAndReopensTheGroupedPoints() throws {
        let csv = "Time,Temp,Quality,Operator\n24,350,0.1,A\n26,350,0.2,B\n28,350,,A\n34,425,8.5,B\n38,475,0.2,A"
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Dinner")
        let sheet = book.sheets[0]
        let command = """
        PLTX C3*C2*C1;
          PROJECT C4;
            DIRECTION 3;
            BASE 0;
          SYMBOL C4;
          EXCLUDE;
            ROWS 5;
          GSAVE "Dinner.png";
            PNGC.
        """
        let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.history.count, 1)
        XCTAssertEqual(output.graphExports.map(\.path), ["Dinner.png"])
        XCTAssertEqual(output.workbook, book)
        let report = try XCTUnwrap(output.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(report.minitabSourceColumns, ["C3", "C2", "C1", "C4"])
        XCTAssertEqual(tables.last?.rows, [
            [.number(1), .number(24), .number(350), .number(0.1), .text("A"), .number(0)],
            [.number(2), .number(26), .number(350), .number(0.2), .text("B"), .number(0)],
            [.number(4), .number(34), .number(425), .number(8.5), .text("B"), .number(0)]
        ])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [report])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
        XCTAssertEqual(reopened.runs.first?.minitabSourceColumns, report.minitabSourceColumns)
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.map(\.values), sheet.columns.map(\.values))
    }
}
