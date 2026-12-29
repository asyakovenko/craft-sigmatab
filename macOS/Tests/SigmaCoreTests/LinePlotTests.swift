import XCTest
@testable import SigmaCore

final class LinePlotTests: XCTestCase {
    func testDeviationMatchesSummaryWhenTheMeanFallsBetweenRepresentableValues() throws {
        let cells: [Cell] = [.number(1e16), .missing, .number(1e16 + 2), .number(1e16 + 2)]
        let summary = try Statistics.describe(cells.map(\.number))
        let expected = try XCTUnwrap(summary.stdev)
        XCTAssertEqual(expected, sqrt(4.0 / 3), accuracy: 1e-12)
        let line = LinePlot.Summary.statistic(.deviation)
        XCTAssertEqual(try XCTUnwrap(line.calculate(cells)), expected, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(HeatmapAnalysis.summarize(cells, by: .deviation)), expected, accuracy: 1e-12)
        let values = cells.compactMap(\.number)
        XCTAssertEqual(try ResamplingMethod.Statistic.deviation.evaluate(values), expected, accuracy: 1e-12)
        XCTAssertEqual(try ResamplingMethod.Statistic.variance.evaluate(values), 4.0 / 3, accuracy: 1e-12)
        XCTAssertNil(try line.calculate([.number(5), .missing]))
        XCTAssertNil(try HeatmapAnalysis.summarize([.missing, .number(5)], by: .deviation))
    }

    func testGroupedFunctionAndProjectRoundTrip() throws {
        let book = try DelimitedWorkbook.read(Data("""
        Operator,Machine,Strength
        B,2,28
        A,2,10
        A,2,16
        B,1,22
        A,1,15
        A,1,17
        """.utf8), name: "Fiber")
        let command = "LPLO MEAN(C3)*C1;\n GROUP C2."
        let result = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, book)
        let report = try XCTUnwrap(result.reports.first)
        let plot = try XCTUnwrap(report.timeSeriesPlot)
        XCTAssertEqual(report.minitabSourceColumns, ["C3", "C1", "C2"])
        XCTAssertEqual(plot.options.timeAxis.scale?.labels(for: 1), ["A"])
        XCTAssertEqual(plot.options.timeAxis.scale?.labels(for: 2), ["B"])
        XCTAssertEqual(plot.series.map(\.name), ["1", "2"])
        XCTAssertEqual(plot.series.map(\.sampleNumbers), [[16, 22], [13, 28]])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(SigmaProject(workbook: book, runs: [report])).write(to: url)
        let read = try WorkbookReading.openProject(url)
        XCTAssertEqual(read.runs.first?.timeSeriesPlot, plot)
        XCTAssertEqual(read.workbook.sheets[0].columns.map(\.values), book.sheets[0].columns.map(\.values))
    }

    func testRowAndColumnSeries() throws {
        let book = try DelimitedWorkbook.read(Data("Label,900,920,940\nA,3,4,\nB,7,8,9".utf8), name: "Profiles")
        let rows = try SessionCommands.execute("LPLOT C2-C4;\n ROWSERIES;\n LABEL C1;\n CONNECT.",
                                               workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(rows.issue)
        let profile = try XCTUnwrap(rows.reports.first?.timeSeriesPlot)
        XCTAssertEqual(profile.series.map(\.name), ["A", "B"])
        XCTAssertEqual(profile.series.map(\.sampleNumbers), [[3, 4, nil], [7, 8, 9]])
        XCTAssertEqual(profile.options.timeAxis.scale?.labels(for: 1), ["900"])
        XCTAssertFalse(profile.options.symbols)
        let columns = try SessionCommands.execute("LPLO(C2-C4)*C1;\n SUMMARIZED.",
                                                  workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(columns.issue)
        let chart = try XCTUnwrap(columns.reports.first?.timeSeriesPlot)
        XCTAssertEqual(chart.series.map(\.name), ["900", "920", "940"])
        XCTAssertEqual(chart.options.timeAxis.scale?.labels(for: 2), ["B"])
        XCTAssertEqual(chart.series[2].sampleNumbers, [nil, 9])
    }

    func testWithinCategoryPercentWithFrequencyAndExcludedRows() throws {
        let book = try DelimitedWorkbook.read(Data("X,G,Y,F\nA,1,8,2\nA,2,4,1\nB,1,6,1\nB,2,2,1\nB,2,10,1".utf8), name: "Weights")
        let command = """
        LPLOT SUM(C3)*C1;
          GROUP C2;
          FREQUENCY C4;
          EXCLUDE;
          ROWS 5;
          PERCENT;
          SLEVEL 1.
        """
        let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.timeSeriesPlot)
        XCTAssertEqual(plot.series.map(\.sampleNumbers), [[80, 75], [20, 25]])
    }
}
