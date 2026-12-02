import XCTest
@testable import SigmaCore

final class WaferPlotTests: XCTestCase {
    func testWaferPlotPreservesTheCoordinateMeanInEachPanel() throws {
        let source = """
        Lot,X,Y,Defects
        1,-2,10,2
        1,-2,10,4
        1,3,10,
        1,3,10,8
        2,-2,10,1
        2,3,15,5
        """
        let book = try DelimitedWorkbook.read(Data(source.utf8), name: "Wafers")
        let result = try SessionCommands.execute("""
            WAFERPLOT C4*C3*C2;
              FMEAN;
              PANEL C1;
              GRADIENT;
                DIVERGING 4;
                GMIN 0;
                GMAX 8.
            """, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, book)
        XCTAssertEqual(result.reports.count, 1)
        let tables = try XCTUnwrap(result.reports.first?.minitabTables)
        let tiles = tables.filter { $0.section == "WAFERPLOT CELLS" }
        XCTAssertEqual(tiles.map(\.title), ["1", "2"])
        guard tiles.count == 2 else { return }
        XCTAssertEqual(tiles[0].rows, [[.number(-2), .number(10), .number(3)], [.number(3), .number(10), .number(8)]])
        XCTAssertEqual(tiles[1].rows, [[.number(-2), .number(10), .number(1)], [.number(3), .number(15), .number(5)]])
        let graph = try XCTUnwrap(WaferPlot(tables: tables))
        XCTAssertEqual(graph.colors, 0...8)
        XCTAssertEqual(graph.center, 4)
        XCTAssertEqual(graph.xBounds, -4.5...5.5)
        XCTAssertEqual(graph.yBounds, 7.5...17.5)
        XCTAssertEqual(graph.colorPosition(9), 1)
        let project = SigmaProject(workbook: book, runs: result.reports)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for (format, data) in [("sigmatab", try project.encode()), ("mpx", try MinitabProjectWriting.encode(project))] {
            let url = directory.appendingPathComponent("Wafers." + format)
            try data.write(to: url)
            let reopened = try WorkbookReading.openProject(url)
            XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
            XCTAssertEqual(reopened.workbook.sheets[0].columns.map(\.values), book.sheets[0].columns.map(\.values))
        }
    }

    func testWaferStatisticsUseReplicatesAndHandleMissingResponses() throws {
        let csv = """
        Lot,X,Y,Defects
        1,4,7,1
        1,4,7,3
        1,4,7,
        1,4,7,5
        2,4,7,1
        """
        let book = try DelimitedWorkbook.read(Data(csv.utf8), name: "Wafers")
        let cases: [(String, Double)] = [
            ("FMEAN", 3), ("SUM", 9), ("FMEDIAN", 3), ("PERCENTILE 25", 1), ("PERCENTILE 60", 3.8),
            ("STDEV", 2), ("FMINIMUM", 1), ("FMAXIMUM", 5), ("PBETWEEN 1 3", 2.0 / 3),
            ("PEQUAL 1 5", 2.0 / 3), ("N", 3), ("NMISSING", 1)
        ]
        for (function, expected) in cases {
            let command = "WAFER C4 * C3 * C2;\n\(function);\nSEPARATE C1;\nGRADIENT;\nVIRIDIS."
            let execution = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
            XCTAssertNil(execution.issue, command)
            XCTAssertEqual(execution.reports.count, 2)
            let graph = try XCTUnwrap(WaferPlot(tables: try XCTUnwrap(execution.reports.first?.minitabTables)))
            XCTAssertEqual(graph.gradient, .viridis)
            XCTAssertEqual(try XCTUnwrap(graph.panels[0].tiles[0].value), expected, accuracy: 1e-12)
        }
        let invalid = try SessionCommands.execute("WAFERPLOT C4 * C3 * C2;\nPEQUAL 1;\nGRADIENT;\nGMAX 100.",
                                                  workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.reports.isEmpty)
    }
}
