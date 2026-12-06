import XCTest
@testable import SigmaCore

final class VariabilityChartTests: XCTestCase {
    func testVariabilityChartUsesReplicatesAndRetainsGraphInProjects() throws {
        let data = """
        Strength,Metal,Time
        2,A,100
        4,A,100
        9,A,150
        10,B,100
        ,B,150
        14,B,100
        """
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Sintering")
        let command = """
        NMVARCHART;
          RESPONSE C1;
          FACTORS C2 C3;
          DATAON;
          RANGE;
          CELLON;
          MUAON;
          OMEAN;
          GSTD;
            SMEAN.
        """
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, book)
        let report = try XCTUnwrap(result.reports.first)
        let tables = try XCTUnwrap(report.minitabTables)
        let chart = try XCTUnwrap(VariabilityChart(tables: tables))
        XCTAssertEqual(chart.brushableRows, [1, 2, 3, 4, 6])
        XCTAssertEqual(chart.groups.map { $0.observations.map(\.row) }, [[1, 2], [3], [4, 6]])
        XCTAssertEqual(chart.bands(at: 0).map(\.mean), [5, 12])
        XCTAssertEqual(chart.overallMean, 7.8, accuracy: 1e-12)
        XCTAssertTrue(chart.settings.deviations)
        XCTAssertTrue(chart.settings.deviationMean)
        let cells = try XCTUnwrap(tables.first { $0.section == "NMVARCHART CELLS" })
        XCTAssertEqual(cells.rows.map { Array($0.prefix(6)) }, [
            [.text("A"), .number(100), .number(2), .number(3), .number(2), .number(4)],
            [.text("A"), .number(150), .number(1), .number(9), .number(9), .number(9)],
            [.text("B"), .number(100), .number(2), .number(12), .number(10), .number(14)]
        ])
        XCTAssertEqual(try XCTUnwrap(cells.rows[0][6].number), sqrt(2), accuracy: 1e-12)
        XCTAssertEqual(cells.rows[1][6], .missing)
        XCTAssertEqual(try XCTUnwrap(cells.rows[2][6].number), sqrt(8), accuracy: 1e-12)
        let project = SigmaProject(workbook: book, runs: [report])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for (format, data) in [("sigmatab", try project.encode()), ("mpx", try MinitabProjectWriting.encode(project))] {
            let url = directory.appendingPathComponent("Sintering." + format)
            try data.write(to: url)
            let reopened = try WorkbookReading.openProject(url)
            XCTAssertEqual(reopened.runs.first?.minitabTables, tables)
            let restored = try XCTUnwrap(VariabilityChart(tables: try XCTUnwrap(reopened.runs.first?.minitabTables)))
            XCTAssertEqual(restored.settings, chart.settings)
            XCTAssertEqual(restored.brushableRows, chart.brushableRows)
            XCTAssertEqual(reopened.workbook.sheets[0].columns.map(\.values), book.sheets[0].columns.map(\.values))
        }
    }

    func testGraphBuilderUsesIndependentGroupsAndSharedLogScale() throws {
        let data = """
        Strength,Metal,Shift,Site
        2,A,1,X
        4,A,2,X
        9,A,1,Y
        10,B,2,Y
        14,B,1,Y
        """
        let book = try DelimitedWorkbook.read(Data(data.utf8), name: "Sintering")
        let sheet = book.sheets[0]
        var input = GraphBuilder.Input()
        input.columns = [.measurements: ["C1"], .factors: ["C2"], .group: ["C3", "C4"]]
        input.variability.allByCombinations = false
        input.variability.sameScale = true
        input.variability.logarithmic = true
        input.variability.spread = .box
        input.variability.jitter = true
        input.variability.deviations = true
        let command = try XCTUnwrap(input.command(for: .variability, in: sheet))
        let result = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let charts = try result.reports.map { try XCTUnwrap(VariabilityChart(tables: try XCTUnwrap($0.minitabTables))) }
        XCTAssertEqual(charts.compactMap(\.panel), ["Shift = 1", "Shift = 2", "Site = X", "Site = Y"])
        XCTAssertEqual(charts.map(\.bounds), Array(repeating: 2...14, count: 4))
        XCTAssertTrue(charts.allSatisfy {
            $0.settings.logarithmic && $0.settings.spread == .box && !$0.settings.deviations && $0.jitterSeed > 0
        })
        XCTAssertEqual(charts.map(\.brushableRows), [[1, 3, 5], [2, 4], [1, 2], [3, 4, 5]])

        input.variability.points = false
        let averages = try XCTUnwrap(input.command(for: .variability, in: sheet))
        let resultWithoutPoints = try SessionCommands.execute(averages, workbook: book, sheetID: sheet.id)
        let chartWithoutPoints = try XCTUnwrap(resultWithoutPoints.reports.first?.minitabTables.flatMap(VariabilityChart.init))
        XCTAssertTrue(chartWithoutPoints.brushableRows.isEmpty)
    }
}
