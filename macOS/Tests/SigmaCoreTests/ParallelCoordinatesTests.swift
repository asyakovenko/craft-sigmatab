import XCTest
@testable import SigmaCore

final class ParallelCoordinatesTests: XCTestCase {
    func testPercentOfRangeAndRoundTrip() throws {
        let book = try DelimitedWorkbook.read(Data("Drug,X,Y\nDrug 1,0,20\nDrug 2,2,15\nDrug 10,4,10".utf8),
                                              name: "Profiles")
        let sheet = book.sheets[0]
        let result = try SessionCommands.execute("PARPLOT C2-C3;\nRLABEL C1.", workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, book)
        let run = try XCTUnwrap(result.reports.first)
        let table = try XCTUnwrap(run.minitabTables?.first)
        XCTAssertEqual(table.rows[0].suffix(2).map(\.number), [0, 10])
        XCTAssertEqual(table.rows[1].suffix(2).map(\.number), [4, 20])
        XCTAssertEqual(table.rows.dropFirst(2).map { $0.suffix(2).map(\.number) }, [[0, 20], [2, 15], [4, 10]])
        XCTAssertEqual(run.minitabSourceColumns, ["C2", "C3", "C1"])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [run])).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.first?.minitabTables, run.minitabTables)
        XCTAssertEqual(reopened.runs.first?.minitabSourceColumns, run.minitabSourceColumns)
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.map(\.values), sheet.columns.map(\.values))
    }

    func testMeanPanelsKeepSharedScaleAndUseIndependentStrata() throws {
        let book = try DelimitedWorkbook.read(Data("""
        X,Y,G,A,B
        0,100,1,L,X
        2,200,1,L,Y
        4,300,2,L,Y
        6,400,2,H,X
        8,500,2,H,Y
        """.utf8), name: "Profiles")
        let command = "PARPLOT C1-C2;\nMEAN C3;\nMULTIPLE C4 C5;\nINDEPENDENT;\nSCALE 2;\nSHARED."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let tables = try XCTUnwrap(output.reports.first?.minitabTables)
        XCTAssertEqual(tables.map(\.title), ["A = H", "A = L", "B = X", "B = Y"])
        let l = tables[1]
        XCTAssertEqual(l.rows.dropFirst(2).map { $0.suffix(2).map(\.number) }, [[1, 150], [4, 300]])
        for panel in tables {
            XCTAssertEqual(panel.rows[0].suffix(2).map(\.number), [0, 0])
            XCTAssertEqual(panel.rows[1].suffix(2).map(\.number), [500, 500])
        }
    }

    func testStandardUnitsUseCommonZRangeAndSortByDeviation() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y\n0,10\n1,10\n2,10\n3,50".utf8), name: "Profiles")
        let output = try SessionCommands.execute("PARP C1 C2;\nSCALE 2;\nSTANDARD;\nSORT.",
                                                 workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let table = try XCTUnwrap(output.reports.first?.minitabTables?.first)
        XCTAssertEqual(Array(table.headers.suffix(2)), ["Y", "X"])
        let low = table.rows[0].suffix(2).map(\.number)
        let high = table.rows[1].suffix(2).map(\.number)
        XCTAssertEqual(try XCTUnwrap(low[0]), 20 - 30 / sqrt(5.0 / 3.0), accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(low[1]), 0, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(high[0]), 50, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(high[1]), 1.5 + 1.5 * sqrt(5.0 / 3.0), accuracy: 1e-12)

        let rejected = try SessionCommands.execute("PARPLOT C1 C2;\nSCALE 2;\nMINMAX;\nSORT.",
                                                   workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNotNil(rejected.issue)
        XCTAssertTrue(rejected.reports.isEmpty)
    }

    func testSharedScaleSortsByKurtosisAndRetainsMissingCoordinates() throws {
        let book = try DelimitedWorkbook.read(Data("""
        Flat,Peak,Group,Label
        0,0,A,One
        0,0,A,Two
        ,0,B,Three
        1,0,B,Four
        1,0,A,Five
        1,50,B,Six
        """.utf8), name: "Profiles")
        let result = try SessionCommands.execute("PARPLOT C1 C2;\nGROUP C3;\nRLABEL C4;\nSCALE 2;\nSHARED;\nSORT.",
                                                 workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let plot = try XCTUnwrap(ParallelCoordinates(table: tables[0]))
        XCTAssertEqual(plot.axes.map(\.label), ["Peak", "Flat"])
        XCTAssertEqual(plot.axes.map(\.bounds), [0...50, 0...50])
        XCTAssertEqual(plot.profiles.map(\.style), [0, 0, 1, 1, 0, 1])
        XCTAssertEqual(plot.profiles[2].row, 3)
        XCTAssertEqual(plot.profiles[2].label, "Three")
        XCTAssertEqual(plot.profiles[2].values, [0, nil])
    }
}
