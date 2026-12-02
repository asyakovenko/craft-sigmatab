import XCTest
@testable import SigmaCore

final class MarginalPlotTests: XCTestCase {
    func testDateAxisPreservesLabelsAndReferenceLines() throws {
        let dates = Column(id: "C1", name: "Date", kind: .dateSerial, values: [.number(46_000), .number(46_001)], dateDisplay: .date)
        let response = Column(id: "C2", name: "Value", kind: .numeric, values: [.number(3), .number(4)])
        let book = Workbook(name: "Marginal", sheets: [Worksheet(id: 0, name: "Dates", rowCount: 2, columns: [dates, response])])
        let output = try SessionCommands.execute("MARGPLOT C2 * C1;\nAXLABEL 1 \"Sampling date\";\nREFERENCE 1 45999;\nMGRID 2;\nNOGRID 2.",
                                                 workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.minitabTables.flatMap(MarginalPlot.init))
        XCTAssertEqual(plot.x.name, "Sampling date")
        XCTAssertEqual(plot.x.dateDisplay, .date)
        XCTAssertEqual(plot.x.references, [45_999])
        XCTAssertTrue(plot.x.domain.contains(45_999))
        XCTAssertFalse(plot.y.grid)
        XCTAssertTrue(plot.y.minorGrid)
        let invalid = try SessionCommands.execute("MARGPLOT C2 * C1;\nOPTION 4.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
    }

    func testScatterplotMultiplePairsKeepsMissingRowsAlignedAndReopens() throws {
        let first = Column(id: "C1", name: "Time", kind: .dateSerial,
                           values: [.number(46000), .number(46001), .number(46003)], dateDisplay: .date)
        let second = Column(id: "C2", name: "After", kind: .numeric, values: [.number(5), .missing, .number(2)])
        let third = Column(id: "C3", name: "Before", kind: .numeric, values: [.number(4), .number(8), .number(7)])
        let book = Workbook(name: "Scatter", sheets: [Worksheet(id: 0, name: "Dates", rowCount: 3, columns: [first, second, third])])
        let output = try SessionCommands.execute("PLOT (C2 C3)*C1 C1*C3;\nSYMBOL;\nWTITLE 'Observations'.",
                                                 workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.map(\.inputs), [["After", "Time"], ["Before", "Time"], ["Time", "Before"]])
        XCTAssertEqual(output.reports.map(\.minitabSourceColumns), [["C2", "C1"], ["C3", "C1"], ["C1", "C3"]])
        XCTAssertEqual(output.reports.map(\.title), Array(repeating: "Observations", count: 3))
        let project = SigmaProject(workbook: book, runs: output.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let tables = try XCTUnwrap(restored.runs.first?.minitabTables)
        let plot = try XCTUnwrap(MarginalPlot(tables: tables))
        XCTAssertEqual(plot.margins, .none)
        XCTAssertEqual(plot.points.map(\.x), [46000, 46003])
        XCTAssertEqual(plot.points.map(\.y), [5, 2])
        XCTAssertEqual(plot.x.dateDisplay, .date)
        XCTAssertTrue(plot.x.bins.isEmpty)
        XCTAssertTrue(plot.y.bins.isEmpty)
        let invalid = try SessionCommands.execute("PLOT C2*.", workbook: book, sheetID: 0)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.reports.isEmpty)
    }

    func testScatterGroupsKeepSymbolsAndWeightedRegressionSeparate() throws {
        let book = try DelimitedWorkbook.read(Data("X,Y,Type,Weight\n1,2,A,1\n3,6,A,1\n5,0,A,0\n2,5,B,2\n3,3,B,1\n3,8,B,3\n4,*,B,1".utf8), name: "Groups")
        let output = try SessionCommands.execute("PLOT C2*C1;\nSYMBOL C3;\nREGRESS C3;\nFREQUENCY C4.",
                                                 workbook: book, sheetID: 0)
        XCTAssertNil(output.issue)
        let report = try XCTUnwrap(output.reports.first)
        XCTAssertEqual(report.minitabSourceColumns, ["C2", "C1", "C3", "C4"])
        let plot = try XCTUnwrap(report.minitabTables.flatMap(MarginalPlot.init))
        XCTAssertEqual(plot.groupLabels, ["A", "B"])
        XCTAssertEqual(plot.points.map(\.group), [0, 0, 1, 1, 1])
        XCTAssertEqual(plot.regressionLines.map(\.group), [0, 1])
        XCTAssertEqual(plot.regressionLines.map(\.xEnd), [3, 3])
        XCTAssertEqual(plot.regressionLines[0].yEnd, 6, accuracy: 1e-12)
        XCTAssertEqual(plot.regressionLines[1].yStart, 5, accuracy: 1e-12)
        XCTAssertEqual(plot.regressionLines[1].yEnd, 6.75, accuracy: 1e-12)
        XCTAssertTrue(plot.showsSymbols)
        let onlyLine = try SessionCommands.execute("PLOT C2*C1;\nREGRESS.", workbook: book, sheetID: 0)
        let restored = try XCTUnwrap(onlyLine.reports.first?.minitabTables.flatMap(MarginalPlot.init))
        XCTAssertFalse(restored.showsSymbols)
        XCTAssertEqual(restored.regressionLines.count, 1)
    }

    func testWeightedCompletePairsAndAxisChoicesRoundTrip() throws {
        let workbook = try DelimitedWorkbook.read(Data("Time,Recovery,Count\n1,5,2\n2,4,3\n3,*,1\n4,2,0\n5,1,1".utf8), name: "Marginal")
        let command = """
        MARGPLOT C2 * C1;
          FREQUENCY C3;
          OPTION 1.
        MARGPLOT C2 * C1;
          OPTION 2;
          MARGIN 1;
          EXCLUDE;
          ROWS 1.
        MARGPLOT C2 * C1;
          OPTION 3;
          MARGIN 2.
        """
        let result = try SessionCommands.execute(command, workbook: workbook, sheetID: 0)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.workbook, workbook)
        XCTAssertEqual(result.reports.count, 3)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        try MinitabProjectWriting.encode(SigmaProject.decode(project.encode())).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let plots = restored.runs.compactMap { $0.minitabTables.flatMap(MarginalPlot.init) }
        XCTAssertEqual(plots.count, 3)
        let histogram = try XCTUnwrap(plots.first)
        XCTAssertEqual(histogram.x.name, "Time")
        XCTAssertEqual(histogram.y.name, "Recovery")
        XCTAssertEqual(histogram.points.map(\.x), [1, 2, 5])
        XCTAssertEqual(histogram.points.map(\.y), [5, 4, 1])
        XCTAssertEqual(histogram.points.map(\.count), [2, 3, 1])
        XCTAssertEqual(histogram.x.bins.reduce(0) { $0 + $1.count }, 6)
        XCTAssertEqual(histogram.y.bins.reduce(0) { $0 + $1.count }, 6)
        let box = try XCTUnwrap(plots.dropFirst().first)
        XCTAssertEqual(box.x.box?.median, 4)
        XCTAssertNil(box.y.box)
        let dots = try XCTUnwrap(plots.last)
        XCTAssertTrue(dots.x.bins.isEmpty)
        XCTAssertEqual(dots.y.bins.reduce(0) { $0 + $1.count }, 4)
    }
}
