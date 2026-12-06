import XCTest
@testable import SigmaCore

final class TrendAnalysisTests: XCTestCase {
    func testPublishedQuadraticTrendAndStorage() throws {
        let path = ProcessInfo.processInfo.environment["MINITAB_TREND_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/trend-analysis"
        let url = URL(fileURLWithPath: path).appendingPathComponent("TennisRacquetSales.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide TennisRacquetSales.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let sheet = try XCTUnwrap(workbook.sheets.first)
        let execution = try SessionCommands.execute("""
            TREND 'Racquets';
              QUADRATIC;
              FORECASTS 3;
              MONTH;
              YEAR;
              START 1 2021;
              GFOURPACK;
              FITS C3;
              RESIDUALS C4;
              FSTORE C5;
              BRIEF 2.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(execution.issue)
        let report = try XCTUnwrap(execution.reports.first)
        let trend = try XCTUnwrap(report.trendAnalysis)
        XCTAssertEqual(trend.forecasts.map(\.period), [61, 62, 63])
        XCTAssertEqual(trend.options.timeAxis.scale?.labels(for: 61), ["1", "2026"])
        XCTAssertEqual(trend.diagnostics?.normal?.count, 60)
        XCTAssertTrue(trend.options.showValues)
        let metrics = Dictionary(uniqueKeysWithValues: report.metrics.map { ($0.name, $0.value) })
        for (label, expected) in [("MAPE (%)", 2.474), ("MAD", 9.462), ("MSD", 135.701)] {
            XCTAssertEqual(try XCTUnwrap(metrics[label]), expected, accuracy: 0.0005)
        }
        let outputs = execution.worksheet.columns
        XCTAssertEqual(outputs[2].sampleNumbers.count, 60)
        XCTAssertEqual(outputs[3].sampleNumbers.count, 60)
        XCTAssertEqual(outputs[4].sampleNumbers.count, 3)
        for (actual, expected) in zip(outputs[4].sampleNumbers, [528.984, 535.249, 541.608]) {
            XCTAssertEqual(try XCTUnwrap(actual), expected, accuracy: 0.0005)
        }
        let project = SigmaProject(workbook: execution.workbook, runs: execution.reports)
        let reopened = try SigmaProject.decode(project.encode())
        XCTAssertEqual(reopened, project)
        XCTAssertFalse(reopened.isOutdated(report))

        let exchange = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: exchange) }
        try MinitabProjectWriting.encode(project).write(to: exchange)
        let imported = try WorkbookReading.openProject(exchange)
        let saved = try XCTUnwrap(imported.runs.first { $0.trendAnalysis != nil })
        XCTAssertEqual(saved.trendAnalysis, trend)
        XCTAssertEqual(saved.metrics, report.metrics)
        XCTAssertEqual(saved.minitabSourceColumns, ["C1"])
        XCTAssertTrue(saved.minitabCommandLines?.contains { $0.contains("FORECASTS 3") } == true)
        XCTAssertFalse(imported.isOutdated(saved))

        var changed = imported
        try changed.workbook.sheets[0].editCell(row: 0, columnID: "C1", text: "999")
        try MinitabProjectWriting.encode(changed).write(to: exchange, options: .atomic)
        let historical = try WorkbookReading.openProject(exchange)
        let old = try XCTUnwrap(historical.runs.first { $0.trendAnalysis != nil })
        XCTAssertEqual(old.trendAnalysis, trend)
        XCTAssertTrue(historical.isOutdated(old))
    }

    func testHistoricalLinearForecastAndAtomicStorage() throws {
        let series = Column(id: "C1", name: "Series", kind: .numeric,
                            values: [.number(5), .number(8), .missing, .number(14), .number(20), .number(24)])
        let sheet = Worksheet(id: 1, name: "Study", rowCount: 6, columns: [series])
        let workbook = Workbook(name: "Study", sheets: [sheet])
        let execution = try SessionCommands.execute("""
            TREND C1;
              FORECASTS 2;
              ORIGIN 4;
              PRIORS 2 3;
              WEIGHTS 0.5 1;
              FSTORE C2.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(execution.issue)
        let report = try XCTUnwrap(execution.reports.first?.trendAnalysis)
        XCTAssertNotNil(report.current.values[2])
        XCTAssertNil(report.residuals[2])
        XCTAssertEqual(report.forecasts.map(\.period), [5, 6])
        let prior = try XCTUnwrap(report.previous)
        let blend = try XCTUnwrap(report.blended)
        XCTAssertEqual(prior.coefficients, [2, 3])
        XCTAssertEqual(blend.coefficients[0], (report.current.coefficients[0] + 2) / 2, accuracy: 1e-12)
        XCTAssertEqual(blend.coefficients[1], report.current.coefficients[1], accuracy: 1e-12)
        let output = try XCTUnwrap(execution.worksheet.columns.last)
        XCTAssertEqual(output.sampleNumbers.count, 2)
        XCTAssertEqual(try XCTUnwrap(output.sampleNumbers.first ?? nil), 17, accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(output.sampleNumbers.last ?? nil), 20, accuracy: 1e-10)
        let invalid = try SessionCommands.execute("""
            TREND C1;
              FITS C2;
              RESIDUALS C2.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, workbook)
    }

    func testPublishedOlympicsSCurve() throws {
        let counts = [136, 149, 151, 150, 163, 172, 195, 198, 203, 221, 237, 257, 271, 300, 301, 302, 302, 306]
        let column = Column(id: "C1", name: "Olympic Events", kind: .numeric, values: counts.map { .number(Double($0)) })
        var options = TrendAnalysis.Options()
        options.model = .sCurve
        options.horizon = 3
        let trend = try TrendAnalysis.fit(column, options: options)
        let p = trend.current.coefficients
        XCTAssertEqual(trend.current.numerator, 1_000)
        XCTAssertEqual(p[0], 1.06008, accuracy: 0.000005)
        XCTAssertEqual(p[1], 7.01190, accuracy: 0.000005)
        XCTAssertEqual(p[2], 0.930483, accuracy: 0.0000005)
        XCTAssertEqual(1000 / (p[0] + p[1]), 123.885, accuracy: 0.0005)
        XCTAssertEqual(1000 / p[0], 943.323, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(trend.current.accuracy.mape), 3.715, accuracy: 0.0005)
        XCTAssertEqual(trend.current.accuracy.mad, 8.697, accuracy: 0.0005)
        XCTAssertEqual(trend.current.accuracy.msd, 133.055, accuracy: 0.0005)
    }

    func testGrowthAndSCurveKeepTimePositionsWithMissingValues() throws {
        let y: (Int) -> Double = { 20 * pow(1.08, Double($0)) }
        let growth = Column(id: "C1", name: "Growth", kind: .numeric,
                            values: (1...10).map { $0 == 4 ? .missing : .number(y($0)) })
        var options = TrendAnalysis.Options()
        options.model = .growth
        options.horizon = 2
        let exponential = try TrendAnalysis.fit(growth, options: options)
        XCTAssertEqual(exponential.current.coefficients[0], 20, accuracy: 1e-11)
        XCTAssertEqual(exponential.current.coefficients[1], 1.08, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(exponential.forecasts.last).value, y(12), accuracy: 1e-10)

        let logistic: (Int) -> Double = { 500 / (1 + 12 * pow(0.78, Double($0))) }
        let column = Column(id: "C1", name: "S curve", kind: .numeric,
                            values: (1...17).map { $0 == 5 || $0 == 9 ? .missing : .number(logistic($0)) })
        options.model = .sCurve
        let fitted = try TrendAnalysis.fit(column, options: options)
        XCTAssertEqual(fitted.current.values[4], logistic(5), accuracy: 1e-9)
        XCTAssertNil(fitted.residuals[4])
        XCTAssertEqual(try XCTUnwrap(fitted.forecasts.last).value, logistic(19), accuracy: 1e-9)
        let invalid = Column(id: "C1", name: "Invalid", kind: .numeric, values: [.number(5), .number(0), .number(1)])
        XCTAssertThrowsError(try TrendAnalysis.fit(invalid, options: options))
    }
}
