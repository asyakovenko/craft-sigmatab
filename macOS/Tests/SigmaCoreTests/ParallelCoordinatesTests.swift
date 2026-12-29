import XCTest
@testable import SigmaCore

final class ParallelCoordinatesTests: XCTestCase {
    func testNativeParallelPlotPreservesPaddedAxesAndProfiles() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: root)
            .appendingPathComponent("releases/20261218_D69_D75_ACCEPTANCE/D69-D75-Graph-1218.MPX")
        let project = try WorkbookReading.openProject(file)
        let graphs = project.runs.flatMap { $0.minitabGraphs ?? [] }
        let plot = try XCTUnwrap(graphs.compactMap { $0.tables?.first.flatMap(ParallelCoordinates.init(table:)) }.first)
        XCTAssertEqual(plot.axes.map(\.label), ["C1", "C3"])
        XCTAssertEqual(plot.axes.map(\.bounds), [10.915...12.785, 1.2...18.8])
        XCTAssertEqual(plot.profiles.count, 24)
        let sheet = try XCTUnwrap(project.workbook.sheets.first)
        for (i, profile) in plot.profiles.enumerated() {
            XCTAssertEqual(profile.row, i + 1)
            XCTAssertEqual(profile.label, "Row \(i + 1)")
            XCTAssertEqual(profile.values, [sheet.columns[0].values[i].number, sheet.columns[2].values[i].number])
        }
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testNativeParallelPlotRejectsTruncatedSeriesAndInvalidRanges() throws {
        func table(_ values: String, _ maximum: Int) throws -> MinitabProjectTable? {
            let json = """
            {"DisplayLegend":false,"XAxis":{"ClassId":1389,"Opposite":false,"CategoricalLevels":[["A","B"]]},
             "YAxis":{"ClassId":1388,"Ranges":[{"Min":0,"Max":5},{"Min":1,"Max":\(maximum)}]},
             "Series":{"ClassId":1385,"Labels":["a","b"],"GroupIndices":[],"RowIndices":[],"data":[[3,4],\(values)]}}
            """
            return try JSONDecoder().decode(ParallelCoordinates.NativePlot.self, from: Data(json.utf8)).table
        }
        XCTAssertNotNil(try table("[2,null]", 3))
        XCTAssertNil(try table("[2]", 3))
        XCTAssertNil(try table("[2,3]", 0))
        XCTAssertNil(try table("[2,4]", 3))
    }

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

    func testStandardizedAxesAndAreaRetainOrderAtLargeOffsets() throws {
        let offsets: [[Double]] = [
            [-4, 4, -10, -12, -2, -14, -14, -2, -12, -10, 4, -4, 0],
            [16, -16, 6, 6, -16, 16, -12, 14, 18, 0, -2, 12, 4],
            [-6, -2, -20, -18, 4, 4, -18, -20, -2, -6, 10, 4, 18]
        ]
        for shift in [1e16, -1e16] {
            let columns = offsets.enumerated().map { index, values in
                Column(id: "C\(index + 1)", name: "X\(index + 1)", kind: .numeric,
                       values: values.map { .number(shift + $0) })
            }
            let sheet = Worksheet(id: 0, name: "Study", rowCount: offsets[0].count, columns: columns)
            let output = try SessionCommands.execute("""
                PARPLOT C1-C3;
                  SCALE 2;
                  STANDARD;
                  SORT.
                PARPLOT C1-C3;
                  SCALE 2;
                  SHARED;
                  SORT.
                ARGRAPH C1-C3;
                  ORDER.
                """, workbook: Workbook(name: "Study", sheets: [sheet]), sheetID: 0)
            XCTAssertNil(output.issue)
            XCTAssertEqual(output.reports.count, 3)
            let expected = ["X3", "X2", "X1"]
            for report in output.reports.prefix(2) {
                let table = try XCTUnwrap(report.minitabTables?.first)
                XCTAssertEqual(Array(table.headers.suffix(3)), expected)
            }
            let table = try XCTUnwrap(output.reports.first?.minitabTables?.first)
            XCTAssertEqual(table.rows[0].suffix(3).compactMap(\.number), [shift - 24, shift - 16, shift - 16])
            XCTAssertEqual(table.rows[1].suffix(3).compactMap(\.number), [shift + 18, shift + 26, shift + 6])
            XCTAssertEqual(output.reports.last?.timeSeriesPlot?.series.map(\.name), expected)
        }
    }

    func testIdenticalDistributionsKeepColumnOrderWhenRowsDiffer() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Z\n-16,6,2\n12,-2,-2\n-16,2,6\n2,-16,-16\n-2,12,12\n6,-16,-16".utf8), name: "Study")
        let output = try SessionCommands.execute("PARPLOT C1-C3;\nSCALE 2;\nSHARED;\nSORT.", workbook: book, sheetID: 0)
        let table = try XCTUnwrap(output.reports.first?.minitabTables?.first)
        XCTAssertEqual(Array(table.headers.suffix(3)), ["X", "Y", "Z"])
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
