import XCTest
@testable import SigmaCore

final class AreaGraphTests: XCTestCase {
    func testNativeStackedAreaChecksSavedBoundaries() throws {
        guard let root = ProcessInfo.processInfo.environment["MINITAB_SAMPLES"] else {
            throw XCTSkip("MINITAB_SAMPLES is not set")
        }
        let file = URL(fileURLWithPath: root)
            .appendingPathComponent("releases/20261218_D69_D75_ACCEPTANCE/D69-D75-Graph-1218.MPX")
        let project = try WorkbookReading.openProject(file)
        let run = try XCTUnwrap(project.runs.first { $0.minitabGraphs?.first?.title.hasPrefix("Stacked Area") == true })
        let plot = try XCTUnwrap(run.minitabGraphs?.first?.tables?.first?.stackedAreaPlot)
        XCTAssertEqual(plot.series.map(\.name), ["C1", "C3"])
        XCTAssertEqual(plot.rowCount, 24)
        var sheet = try XCTUnwrap(project.workbook.sheets.first)
        for row in 0..<plot.rowCount {
            let bands = plot.areaBands(at: row)
            let lower = try XCTUnwrap(sheet.columns[2].values[row].number)
            let upper = try XCTUnwrap(sheet.columns[0].values[row].number)
            XCTAssertEqual(bands.map { $0?.base }, [lower, 0])
            XCTAssertEqual(bands.map { $0?.total }, [lower + upper, lower])
        }
        let data = try XCTUnwrap(run.minitabGraphCommand?.members.first { $0.key.hasSuffix("/figure.json") }?.value)
        let area = try JSONDecoder().decode(MinitabAreaDocument.self, from: data)
        XCTAssertNotNil(area.table(source: sheet))
        var replaced = sheet
        let original = sheet.columns[0]
        try replaced.deleteColumn(id: original.id)
        try replaced.addColumn(name: original.name, kind: original.kind)
        XCTAssertEqual(replaced.columns.last?.id, original.id)
        replaced.columns[replaced.columns.count - 1].values = original.values
        XCTAssertNil(area.table(source: replaced))
        sheet.columns[0].values[23] = .number(100)
        XCTAssertNil(area.table(source: sheet))
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testCalendarStackAndProjectRoundTrip() throws {
        let book = try DelimitedWorkbook.read(Data("Trade,Food,Metals\n3,6,1\n4,2,3\n3,7,1".utf8), name: "Employment")
        let sheet = book.sheets[0]
        let command = "ARGRAPH C1-C3;\nMONTH;\nYEAR;\nSTART 1 2022;\nGSAVE 'area.png'."
        let output = try SessionCommands.execute(command, workbook: book, sheetID: sheet.id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.workbook, book)
        let report = try XCTUnwrap(output.reports.first)
        let plot = try XCTUnwrap(report.timeSeriesPlot)
        XCTAssertEqual(plot.series.map(\.name), ["Trade", "Food", "Metals"])
        XCTAssertEqual(plot.options.timeAxis.scale?.labels(for: 1), ["1", "2022"])
        XCTAssertEqual(plot.options.timeAxis.scale?.labels(for: 3), ["3", "2022"])
        XCTAssertEqual(plot.yDomain(indices: Array(plot.series.indices), facet: plot.facets[0], secondary: false), 0...11)
        XCTAssertEqual(plot.areaBands(at: 0).map { $0?.base }, [7, 1, 0])
        XCTAssertEqual(plot.areaBands(at: 0).map { $0?.total }, [10, 7, 1])
        XCTAssertEqual(report.minitabSourceColumns, ["C1", "C2", "C3"])
        guard case .timeSeries(let exported) = try XCTUnwrap(output.graphExports.first).plot else {
            return XCTFail("Expected ARGRAPH export")
        }
        XCTAssertEqual(exported, plot)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        let project = SigmaProject(workbook: book, runs: [report])
        try MinitabProjectWriting.encode(project).write(to: url)
        let reopened = try WorkbookReading.openProject(url)
        XCTAssertEqual(reopened.runs.first?.timeSeriesPlot, plot)
        XCTAssertEqual(reopened.runs.first?.minitabSourceColumns, ["C1", "C2", "C3"])
        XCTAssertEqual(reopened.workbook.sheets.first?.columns.map(\.values), sheet.columns.map(\.values))
    }

    func testVariationOrderingAndRowSubsetKeepTheOriginalPeriods() throws {
        let book = try DelimitedWorkbook.read(Data("Trade,Food,Metals\n3,6,1\n4,2,3\n3,7,1".utf8), name: "Employment")
        let command = "ARGR C1 C2 C3;\nORDER;\nEXCLUDE;\nROWS 2;\nGAPS.\n"
        let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.timeSeriesPlot)
        XCTAssertEqual(plot.facets[0].rows, [0, 2])
        XCTAssertTrue(plot.usesOriginalIndex)
        XCTAssertEqual(plot.series.map(\.name), ["Food", "Metals", "Trade"])
    }

    func testPanelsAndStylesPreserveSignedSumsAndGaps() throws {
        let book = try DelimitedWorkbook.read(Data("Top,Middle,Bottom,Group\n5,-2,4,A\n3,,2,A\n4,2,1,B".utf8), name: "Panels")
        let command = """
        ARGRAPH C1-C3;
          PANEL C4;
          SEPARATE;
          SCALE 2;
          MIN -2;
          MAX 10;
          AREA;
          COLOR 64 25 43;
          ECOLOR 17;
          ESIZE 2.
        """
        let output = try SessionCommands.execute(command, workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNil(output.issue)
        let plot = try XCTUnwrap(output.reports.first?.timeSeriesPlot)
        XCTAssertEqual(plot.facets.map(\.rows), [[0, 1], [2]])
        XCTAssertEqual(plot.areaBands(at: 0).map { $0?.total }, [7, 2, 4])
        XCTAssertEqual(plot.areaBands(at: 1).map { $0?.total }, [nil, nil, 2])
        XCTAssertEqual(plot.options.area?.fillColors, [64, 25, 43])
        XCTAssertEqual(plot.options.area?.edgeColors, [17])
        XCTAssertEqual(plot.options.area?.edgeWidths, [2])
        XCTAssertEqual(plot.options.area?.separatePanels, true)
        XCTAssertEqual(plot.yDomain(indices: [0, 1, 2], facet: plot.facets[0], secondary: false), -2...10)
        let invalid = try SessionCommands.execute("ARGRAPH C1-C3;\nSCALE 2;\nMIN 10;\nMAX 3.",
                                                  workbook: book, sheetID: book.sheets[0].id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertTrue(invalid.reports.isEmpty)
    }
}
