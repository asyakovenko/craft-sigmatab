import XCTest
@testable import SigmaCore

final class OutlierTestTests: XCTestCase {
    func testGroupedGrubbsMarksOriginalRowsAndRestoresGraph() throws {
        let book = try DelimitedWorkbook.read(
            Data("X,Group\n1,A\n*,A\n2,B\n1.05,A\n2.2,B\n2.1,B\n100,A\n1.1,A\n2.3,B".utf8),
            name: "Outliers")
        let command = """
        OUTLIER C1;
          BY C2;
          ALTERNATIVE 1;
          GOUTLIERPLOT;
          SINDICATOR C3.
        """
        let session = try SessionCommands.execute(command, workbook: book, sheetID: 0)
        XCTAssertNil(session.issue)
        let report = try XCTUnwrap(session.reports.first)
        let test = try XCTUnwrap(report.minitabTables?.first { $0.title == "Критерий Граббса" })
        XCTAssertEqual(test.rows.map { $0[1] }, [.text("A"), .text("B")])
        XCTAssertEqual(test.rows.map { $0[2] }, [.number(4), .number(4)])
        XCTAssertTrue((test.rows[0].last?.number ?? 1) < 0.05)
        XCTAssertTrue((test.rows[1].last?.number ?? 0) >= 0.05)
        XCTAssertEqual(session.worksheet.columns.last?.numbers, [0, 0, 0, 0, 0, 0, 1, 0, 0])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        let project = SigmaProject(workbook: session.workbook, runs: [report])
        try MinitabProjectWriting.encode(SigmaProject.decode(project.encode())).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        let plots = reopened.runs.first?.minitabTables?.compactMap(OutlierTest.Plot.init(table:))
        XCTAssertEqual(plots?.map { $0.points.map(\.row) }, [[1, 4, 7, 8], [3, 5, 6, 9]])
        XCTAssertEqual(plots?.flatMap(\.points).filter(\.outlier).map(\.row), [7])
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.last?.numbers, session.worksheet.columns.last?.numbers)

        let suppressed = try SessionCommands.execute("OUTLIER C1;\nNODEFAULT;\nTMETHOD.", workbook: book, sheetID: 0)
        XCTAssertEqual(suppressed.reports.first?.minitabTables?.compactMap(\.title), ["Метод"])
        let invalid = try SessionCommands.execute("OUTLIER C1;\nALPHA 1;\nSINDICATOR C3.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }
}
