import XCTest
@testable import SigmaCore

final class ContourPlotTests: XCTestCase {
    func testRegularMeshRetainsObservationsAndRoundTrips() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Quality\n0,0,0\n2,0,4\n0,2,6\n2,2,10".utf8), name: "Surface")
        let sheet = book.sheets[0]
        let command = "CONTOURPLOT 'Quality'*C2*C1;\nAPOLYNOMIAL;\nLEVELS 2 4 6 8;\nAREA;\nSYMBOL."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.workbook, book)
        let report = try XCTUnwrap(output.reports.first)
        XCTAssertEqual(report.minitabSourceColumns, ["C3", "C2", "C1"])
        let tables = try XCTUnwrap(report.minitabTables)
        XCTAssertEqual(tables[1].rows, [[.missing, .number(0), .number(2)],
                                        [.number(0), .number(0), .number(4)],
                                        [.number(2), .number(6), .number(10)]])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [report])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
        XCTAssertEqual(reopened.runs.first?.minitabSourceColumns, report.minitabSourceColumns)
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.map(\.values), sheet.columns.map(\.values))
    }

    func testDistanceWeightsAndMultipleResponses() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Z,Q\n0,0,0,5\n2,0,2,7\n0,2,4,9".utf8), name: "Surface")
        let command = """
        CONT (C3-C4)*C2*C1;
          DISTANCE;
          NOSTANDARDIZE;
          POWER 2;
          NMESH 1 3;
          NMESH 2 3;
          NLEVELS 3.
        """
        let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.count, 2)
        let mesh = try XCTUnwrap(output.reports.first?.minitabTables?[1])
        XCTAssertEqual(mesh.rows[0].map(\.number), [nil, 0, 1, 2])
        XCTAssertEqual(mesh.rows[2][2].number, 2)
        XCTAssertEqual(mesh.rows[3][1].number, 4)
        XCTAssertEqual(output.reports.last?.minitabTables?[1].rows[2][2].number, 7)
    }
}
