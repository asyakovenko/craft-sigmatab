import XCTest
@testable import SigmaCore

final class HoltWintersTests: XCTestCase {
    func testPublishedSeasonalInitialization() throws {
        let observations = [1.0, 1, 527, 819.45, 719.04, 1498.47, 788.42, 501.08, 307.90, 20.30, 1, 1,
                            83, 668.21, 1121.28, 1386.84, 1031.18, 988.60, 1380.30, 1005.97, 233.69, 211.87, 2, 2.40]
        var options = HoltWinters.Options(length: 12)
        options.model = .additive
        let result = try HoltWinters.fit(column(observations), options: options)
        let expected = [-490.711, -202.014, 283.615, 558.706, 326.762, 691.278,
                        528.195, 193.456, -293.182, -451.803, -570.297, -574.005]
        XCTAssertEqual(result.initialSeasonal.count, expected.count)
        for (actual, value) in zip(result.initialSeasonal, expected) {
            XCTAssertEqual(actual, value, accuracy: 0.006)
        }
    }

    func testPublishedUtilityForecastAndStorage() throws {
        let directory = ProcessInfo.processInfo.environment["MINITAB_WINTERS_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/holt-winters"
        let file = URL(fileURLWithPath: directory).appendingPathComponent("UtilityUsage.MWX")
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("Provide UtilityUsage.MWX.") }
        let workbook = try WorkbookReading.read(file)
        let run = try SessionCommands.execute("""
            TSWINT 'Electric Charges' 12;
              WEIGHTS 0.2 0.2 0.2;
              FORECASTS 12;
              LOWER 'Lower';
              UPPER 'Upper';
              FSTORE 'Forecast';
              LEVEL 'Level';
              TREND 'Slope';
              SEASONAL 'Season';
              SMOOTHED 'Smooth';
              FITS 'Fits';
              RESIDUALS 'Residuals';
              GFOURPACK;
              BRIEF 2.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        if let issue = run.issue { return XCTFail(issue) }
        let report = try XCTUnwrap(run.reports.first)
        let result = try XCTUnwrap(report.holtWinters)
        XCTAssertEqual(result.forecasts.map(\.period), Array(85...96))
        XCTAssertEqual(result.diagnostics?.normal?.count, 84)
        let expected = [1607.56, 1568.33, 1845.46, 1990.05, 1964.94, 1992.04,
                        2231.43, 2235.76, 2007.06, 1937.18, 1795.32, 1890.92]
        let lower = [1453.52, 1411.87, 1686.32, 1827.96, 1799.63, 1823.29,
                     2059.03, 2059.49, 1826.72, 1752.60, 1606.32, 1697.36]
        let upper = [1761.60, 1724.78, 2004.61, 2152.15, 2130.24, 2160.78,
                     2403.83, 2412.03, 2187.39, 2121.76, 1984.31, 2084.48]
        for (index, point) in result.forecasts.enumerated() {
            XCTAssertEqual(point.value, expected[index], accuracy: 0.0051)
            XCTAssertEqual(point.lower, lower[index], accuracy: 0.0051)
            XCTAssertEqual(point.upper, upper[index], accuracy: 0.0051)
        }
        XCTAssertEqual(try XCTUnwrap(result.mape), 3.76, accuracy: 0.006)
        XCTAssertEqual(result.mad, 62.87, accuracy: 0.006)
        XCTAssertEqual(result.msd, 6448.08, accuracy: 0.006)
        XCTAssertEqual(run.worksheet.columns.count, workbook.sheets[0].columns.count + 9)
        let project = SigmaProject(workbook: run.workbook, runs: run.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        XCTAssertFalse(project.isOutdated(report))

        let exchange = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: exchange) }
        try MinitabProjectWriting.encode(project).write(to: exchange)
        let imported = try WorkbookReading.openProject(exchange)
        let saved = try XCTUnwrap(imported.runs.first { $0.holtWinters != nil })
        XCTAssertEqual(saved.holtWinters, result)
        XCTAssertEqual(saved.metrics, report.metrics)
        XCTAssertEqual(saved.parameters, report.parameters)
        let sourceID = try XCTUnwrap(workbook.sheets[0].columns.first { $0.name == "Electric Charges" }?.id)
        XCTAssertEqual(saved.minitabSourceColumns, [sourceID])
        XCTAssertTrue(saved.minitabCommandLines?.contains { $0.contains("FORECASTS 12") } == true)
        XCTAssertFalse(imported.isOutdated(saved))

        var changed = imported
        try changed.workbook.sheets[0].editCell(row: 0, columnID: sourceID, text: "1")
        try MinitabProjectWriting.encode(changed).write(to: exchange, options: .atomic)
        let historical = try WorkbookReading.openProject(exchange)
        let old = try XCTUnwrap(historical.runs.first { $0.holtWinters != nil })
        XCTAssertEqual(old.holtWinters, result)
        XCTAssertTrue(historical.isOutdated(old))
    }

    func testHistoricalOriginOnlyUsesAvailableData() throws {
        let history = [7.0, 10, 16, 9, 13, 19, 12, 17, 22, 15, 20, 27]
        var options = HoltWinters.Options(length: 3)
        options.model = .additive
        options.horizon = 5
        let baseline = try HoltWinters.fit(column(history), options: options)
        options.origin = history.count
        let later = try HoltWinters.fit(column(history + [20, 24, 40]), options: options)
        XCTAssertEqual(baseline.forecasts, later.forecasts)
        XCTAssertNotEqual(baseline.initialSeasonal, later.initialSeasonal)
    }

    func testShortCycleAndInvalidInputs() throws {
        let series = column([12, 9, 16, 13, 20, 17])
        let workbook = Workbook(name: "Series", sheets: [Worksheet(id: 1, name: "Data", rowCount: 6, columns: [series])])
        let run = try SessionCommands.execute("""
            TSWINT C1 2;
              ADDITIVE;
              FIRST 2;
              WEIGHTS 1 1 0;
              FORECASTS 3;
              ORIGIN 4;
              GVARIABLE C1;
              SMPLOT.
            """, workbook: workbook, sheetID: 1)
        XCTAssertNil(run.issue)
        let result = try XCTUnwrap(run.reports.first?.holtWinters)
        XCTAssertTrue(result.options.plotSmoothed)
        XCTAssertEqual(result.options.first, 2)
        XCTAssertEqual(result.initialTrend, 1.0, accuracy: 1e-12)
        XCTAssertEqual(result.initialSeasonal[0], -16.0 / 7.0, accuracy: 1e-12)
        XCTAssertEqual(result.initialSeasonal[1], 16.0 / 7.0, accuracy: 1e-12)
        XCTAssertEqual(result.diagnostics?.variables.first?.values, series.sampleNumbers)
        for text in ["TSWINT C1 1.", "TSWINT C1 7.", "TSWINT C1 2;\nWEIGHTS 1 2 0;\nFITS C2.",
                     "TSWINT C1 2;\nFIRST 3.", "TSWINT C1 2;\nLOWER C2.",
                     "TSWINT C1 2;\nFITS C2;\nLEVEL C2."] {
            let invalid = try SessionCommands.execute(text, workbook: workbook, sheetID: 1)
            XCTAssertNotNil(invalid.issue, text)
            XCTAssertEqual(invalid.workbook, workbook)
        }
        let missing = Column(id: "C1", name: "Missing", kind: .numeric,
                             values: [.number(1), .missing, .number(3)])
        XCTAssertThrowsError(try HoltWinters.fit(missing, options: .init(length: 2)))
    }

    private func column(_ values: [Double]) -> Column {
        Column(id: "C1", name: "Series", kind: .numeric, values: values.map(Cell.number))
    }
}
