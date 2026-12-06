import XCTest
@testable import SigmaCore

final class GageRunChartTests: XCTestCase {
    func testGageDataThroughSession() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_GAGE_RR_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/crossed-gage-rr"
        let url = URL(fileURLWithPath: folder).appendingPathComponent("GageData.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide GageData.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let output = try SessionCommands.execute("""
            RNGAGE;
              PARTS C1;
              OPERS C2;
              RESPONSE C3.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        XCTAssertNil(output.issue)
        XCTAssertEqual(output.reports.count, 1)
        let result = try XCTUnwrap(output.reports.first?.gageRunChart)
        XCTAssertEqual(result.operators, [.text("A"), .text("B"), .text("C")])
        XCTAssertEqual(result.panels.map(\.id), (1...10).map { .number(Double($0)) })
        XCTAssertEqual(result.count, 90)
        XCTAssertEqual(result.maxTrials, 3)
        XCTAssertEqual(result.center, 0.0014444444444444444, accuracy: 1e-13)
        XCTAssertEqual(result.minimum, -2.16)
        XCTAssertEqual(result.maximum, 2.26)
        XCTAssertEqual(result.panels[0].series[0].points.map(\.value), [0.29, 0.41, 0.64])
        XCTAssertEqual(result.panels[0].series[0].points.map(\.id), [1, 2, 3])
        let project = SigmaProject(workbook: output.workbook, runs: output.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testUnequalRepetitionsUseMeanOfPairMeans() throws {
        let parts = Column(id: "C1", name: "Part", kind: .numeric, values: [1, 1, 1, 2, 2, 2, 2].map(Cell.number))
        let operators = Column(id: "C2", name: "Operator", kind: .text, values: ["A", "A", "B", "A", "B", "B", "B"].map(Cell.text))
        var measures = Column(id: "C3", name: "Measurement", kind: .numeric, values: [1, 3, 10, 2, 14, 20, 24].map(Cell.number))
        let result = try GageRunChart.fit(parts: parts, operators: operators, measurements: measures)
        XCTAssertEqual(result.center, 25.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(result.panels.flatMap(\.series).map { $0.points.count }, [2, 1, 1, 3])
        XCTAssertEqual(result.count, 7)
        measures.values[2] = .missing
        XCTAssertThrowsError(try GageRunChart.fit(parts: parts, operators: operators, measurements: measures))
    }

    func testExplicitTrialLabelsAndHistoricalMean() throws {
        let parts = Column(id: "C1", name: "Part", kind: .numeric, values: [1, 1, 1, 1, 2, 2, 2, 2].map(Cell.number))
        let operators = Column(id: "C2", name: "Operator", kind: .text,
                               values: ["B", "A", "B", "A", "B", "A", "B", "A"].map(Cell.text))
        let measures = Column(id: "C3", name: "Measurement", kind: .numeric, values: [12, 4, 10, 2, 20, 7, 18, 5].map(Cell.number))
        var trials = Column(id: "C4", name: "Trial", kind: .numeric, values: [2, 20, 1, 10, 2, 20, 1, 10].map(Cell.number))
        let sheet = Worksheet(id: 1, name: "Study", rowCount: 8, columns: [parts, operators, measures, trials])
        let workbook = Workbook(name: sheet.name, sheets: [sheet])
        let commands = try SessionCommands.execute("""
            RNGAGE;
              PARTS C1;
              OPERS C2;
              RESPONSE C3;
              TRIALS C4;
              MU -1;
              TITLE "Fixture".
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(commands.issue)
        let chart = try XCTUnwrap(commands.reports.first?.gageRunChart)
        XCTAssertTrue(chart.explicitTrials)
        XCTAssertEqual(chart.center, -1)
        XCTAssertEqual(chart.options.graphTitle, "Fixture")
        XCTAssertEqual(chart.panels[0].series[0].points.map(\.value), [2, 4])
        XCTAssertEqual(chart.panels[0].series[0].points.map(\.trial), [10, 20])
        XCTAssertEqual(chart.panels[0].series[0].points.map(\.id), [4, 2])
        XCTAssertEqual(chart.panels[0].series[1].points.map(\.value), [10, 12])
        let project = SigmaProject(workbook: commands.workbook, runs: commands.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        try MinitabProjectWriting.encode(project).write(to: url)
        let restored = try WorkbookReading.openProject(url)
        let report = try XCTUnwrap(restored.runs.first)
        XCTAssertEqual(report.gageRunChart, chart)
        XCTAssertEqual(report.worksheetID, restored.workbook.sheets.first?.id)
        XCTAssertEqual(report.minitabSourceColumns, ["C1", "C2", "C3", "C4"])
        XCTAssertTrue(report.minitabCommandLines?.contains { $0.contains("TRIALS C4") } == true)
        XCTAssertFalse(restored.isOutdated(report))
        XCTAssertTrue(report.minitabTables?.contains(where: GageRunChart.isExportSummary) == true)

        var edited = restored
        try edited.workbook.sheets[0].editCell(row: 0, columnID: "C3", text: "99")
        try MinitabProjectWriting.encode(edited).write(to: url, options: .atomic)
        let historical = try WorkbookReading.openProject(url)
        let oldReport = try XCTUnwrap(historical.runs.first)
        XCTAssertEqual(oldReport.gageRunChart, chart)
        XCTAssertTrue(historical.isOutdated(oldReport))
        trials.values[2] = .number(2)
        XCTAssertThrowsError(try GageRunChart.fit(parts: parts, operators: operators, measurements: measures, trials: trials))
    }
}
