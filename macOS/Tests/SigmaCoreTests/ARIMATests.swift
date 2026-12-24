import XCTest
@testable import SigmaCore

final class ARIMATests: XCTestCase {
    func testPublishedEmploymentSeries() throws {
        let workbook = try sample("EmploymentTrends")
        let run = try SessionCommands.execute("""
            ARIMA 1 0 0 'Trade' 'Errors' 'Fits' 'Coefficients';
              GACF;
              FORECAST 3 'Forecasts' 'Lower' 'Upper';
              BRIEF 4.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        if let issue = run.issue { return XCTFail(issue) }
        let report = try XCTUnwrap(run.reports.first)
        let result = try XCTUnwrap(report.arima)
        let metrics = Dictionary(uniqueKeysWithValues: report.metrics.map { ($0.name, $0.value) })
        XCTAssertEqual(result.coefficients[0].value, -0.504, accuracy: 0.0005)
        XCTAssertEqual(result.coefficients[1].value, 150.415, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(metrics["Степени свободы"]), 58)
        XCTAssertEqual(try XCTUnwrap(metrics["SS остатков"]), 366.733, accuracy: 0.002)
        XCTAssertEqual(try XCTUnwrap(metrics["MS остатков"]), 6.32299, accuracy: 0.00004)
        XCTAssertEqual(try XCTUnwrap(result.coefficients[0].standardError), 0.114, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(result.coefficients[1].standardError), 0.325, accuracy: 0.0005)
        XCTAssertEqual(try XCTUnwrap(result.mean?.standardError), 0.216, accuracy: 0.0005)
        XCTAssertEqual(result.ljungBox.map(\.lag), [12, 24, 36, 48])
        for (test, expected) in zip(result.ljungBox, [4.05, 12.13, 25.62, 32.09]) {
            XCTAssertEqual(test.statistic, expected, accuracy: 0.0051)
        }
        XCTAssertNotNil(result.acf)
        XCTAssertEqual(try XCTUnwrap(result.acf?.values.first?.limit), 2 / sqrt(60), accuracy: 1e-12)
        XCTAssertNotNil(result.correlations)
        XCTAssertEqual(result.backcastValues.count, result.backcastResiduals.count)
        XCTAssertGreaterThan(result.backcastValues.count, 0)
        let columns = run.worksheet.columns
        XCTAssertEqual(columns.count, workbook.sheets[0].columns.count + 6)
        XCTAssertEqual(columns.first(where: { $0.name == "Errors" })?.sampleNumbers.count, 60)
        XCTAssertEqual(columns.first(where: { $0.name == "Coefficients" })?.sampleNumbers.count, 2)
        XCTAssertEqual(columns.first(where: { $0.name == "Forecasts" })?.sampleNumbers.count, 3)
        let restored = SigmaProject(workbook: run.workbook, runs: run.reports)
        XCTAssertEqual(try SigmaProject.decode(restored.encode()), restored)
        XCTAssertFalse(restored.isOutdated(report))

        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(restored).write(to: file)
        var exchange = try WorkbookReading.openProject(file)
        let reopened = try XCTUnwrap(exchange.runs.first { $0.arima != nil })
        XCTAssertEqual(reopened.arima, result)
        XCTAssertEqual(reopened.metrics, report.metrics)
        XCTAssertEqual(reopened.parameters, report.parameters)
        XCTAssertEqual(reopened.minitabSourceColumns, [workbook.sheets[0].columns[0].id])
        XCTAssertTrue(reopened.minitabCommandLines?.contains { $0.contains("FORECAST 3") } == true)
        XCTAssertFalse(exchange.isOutdated(reopened))
        try exchange.workbook.sheets[0].editCell(row: 0, columnID: workbook.sheets[0].columns[0].id, text: "99")
        try MinitabProjectWriting.encode(exchange).write(to: file, options: .atomic)
        let changed = try WorkbookReading.openProject(file)
        let historical = try XCTUnwrap(changed.runs.first { $0.arima != nil })
        XCTAssertEqual(historical.arima, result)
        XCTAssertTrue(changed.isOutdated(historical))
    }

    func testSeasonalForecastOnPublishedAirlineData() throws {
        let workbook = try sample("AirPassengers")
        let source = try XCTUnwrap(workbook.sheets[0].columns.first(where: { $0.name == "Number of Passengers" }))
        let blank = try XCTUnwrap(workbook.sheets[0].columns.first(where: { $0.name == "Transformed" }))
        XCTAssertTrue(blank.values.allSatisfy { $0 == .missing })
        XCTAssertTrue(blank.sampleNumbers.isEmpty)
        let series = Column(id: "Series", name: "ln(Passengers)", kind: .numeric,
                            values: source.sampleNumbers.map { $0.map { Cell.number(log($0)) } ?? .missing })
        var settings = ARIMA.Options(orders: .init(ar: 0, difference: 1, ma: 1,
                                                  seasonalAR: 1, seasonalDifference: 1, period: 12))
        settings.horizon = 3
        settings.showPACF = true
        let result = try ARIMA.fit(series, options: settings)
        XCTAssertEqual(result.df, 93)
        XCTAssertEqual(result.ss, 0.0311326, accuracy: 0.000003)
        XCTAssertEqual(result.coefficients.map(\.name), ["SAR 12", "MA 1"])
        XCTAssertEqual(result.coefficients[0].value, -0.403, accuracy: 0.002)
        XCTAssertEqual(result.coefficients[1].value, 0.8704, accuracy: 0.001)
        XCTAssertEqual(result.forecasts.map(\.period), [109, 110, 111])
        let published = [(16.6381, 16.6022, 16.6739), (16.8514, 16.8153, 16.8876), (16.8516, 16.8151, 16.8880)]
        for (forecast, expected) in zip(result.forecasts, published) {
            XCTAssertEqual(forecast.value, expected.0, accuracy: 0.00025)
            XCTAssertEqual(forecast.lower, expected.1, accuracy: 0.00025)
            XCTAssertEqual(forecast.upper, expected.2, accuracy: 0.00025)
        }
        XCTAssertTrue(result.residuals.prefix(13).allSatisfy { $0 == nil })
        XCTAssertNotNil(result.pacf)
    }

    func testForecastOriginAndInvalidRequests() throws {
        let original = try sample("EmploymentTrends")
        let series = original.sheets[0].columns[0]
        let history = Column(id: series.id, name: series.name, kind: .numeric, values: Array(series.values.prefix(45)))
        var options = ARIMA.Options()
        options.horizon = 4
        let reference = try ARIMA.fit(history, options: options)
        options.origin = 45
        let historical = try ARIMA.fit(series, options: options)
        XCTAssertEqual(historical.forecasts, reference.forecasts)
        for command in ["ARIMA 0 0 0 C1.", "ARIMA 1 0 0 C1;\nFORECAST 151.",
                        "ARIMA 1 0 0 C1 'Same' 'Same'.", "ARIMA 1 0 0 C1;\nCONSTANT;\nNOCONSTANT."] {
            let invalid = try SessionCommands.execute(command, workbook: original, sheetID: original.sheets[0].id)
            XCTAssertNotNil(invalid.issue, command)
            XCTAssertEqual(invalid.workbook, original)
        }
        let silent = try SessionCommands.execute("ARIMA 1 0 0 C1 C4;\nBRIEF 0.", workbook: original, sheetID: original.sheets[0].id)
        XCTAssertNil(silent.issue)
        XCTAssertEqual(silent.workbook, original)
        XCTAssertTrue(silent.reports.isEmpty)
        let global = try SessionCommands.execute("BRIEF 0.\nARIMA 1 0 0 C1 C4.", workbook: original, sheetID: original.sheets[0].id)
        XCTAssertNil(global.issue)
        XCTAssertEqual(global.workbook, silent.workbook)
        XCTAssertTrue(global.reports.isEmpty)
    }

    private func sample(_ name: String) throws -> Workbook {
        let root = ProcessInfo.processInfo.environment["MINITAB_ARIMA_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/arima"
        let url = URL(fileURLWithPath: root).appendingPathComponent("\(name).MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide \(name).MWX.") }
        return try WorkbookReading.read(url)
    }
}
