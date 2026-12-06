import XCTest
@testable import SigmaCore

final class AutomaticARIMATests: XCTestCase {
    func testPublishedShampooSearchAndAlternativeModel() throws {
        let workbook = try sample("ShampooSales")
        let run = try SessionCommands.execute("""
            ATARIMA 'Sales';
              BMODEL 1 0 2 0 2;
              FORECAST 3;
              SFITS 'Fits';
              SFORECAST 'Forecasts';
              SMODEL.
            AAMODEL 1 2.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        if let issue = run.issue { return XCTFail(issue) }
        XCTAssertEqual(run.reports.count, 2)
        let report = try XCTUnwrap(run.reports.first)
        let metrics = Dictionary(uniqueKeysWithValues: report.metrics.map { ($0.name, $0.value) })
        XCTAssertEqual(try XCTUnwrap(metrics["AICc"]), 400.878, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(metrics["AIC"]), 400.103, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(metrics["BIC"]), 404.769, accuracy: 0.02)
        let result = try XCTUnwrap(report.arima)
        let selection = try XCTUnwrap(report.automaticARIMA)
        XCTAssertEqual(result.options.orders, ARIMA.Orders(ar: 0, difference: 1, ma: 2))
        XCTAssertEqual(selection.objectID, 1)
        XCTAssertEqual(run.reports.last?.automaticARIMA?.selectedRank, 2)
        XCTAssertTrue(selection.candidates.contains { $0.orders.isRandomWalk })
        XCTAssertEqual(selection.candidates.count + selection.failed.count + (selection.iterationLimitedCandidates?.count ?? 0), 9)
        for (forecast, target) in zip(result.forecasts, [563.193, 594.912, 594.912]) {
            XCTAssertEqual(forecast.value, target, accuracy: 0.35)
        }
        XCTAssertTrue(run.worksheet.columns.contains { $0.name == "Fits_1" })
        XCTAssertTrue(run.worksheet.columns.contains { $0.name == "Forecasts_1" })
        let project = SigmaProject(workbook: run.workbook, runs: run.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let exchange = try WorkbookReading.openProject(file)
        XCTAssertEqual(exchange.runs.compactMap(\.arima), project.runs.compactMap(\.arima))
        XCTAssertEqual(exchange.runs.compactMap(\.automaticARIMA), project.runs.compactMap(\.automaticARIMA))
        let source = try XCTUnwrap(workbook.sheets[0].columns.first { $0.name == "Sales" })
        XCTAssertEqual(exchange.runs.first?.minitabSourceColumns, [source.id])
        XCTAssertTrue(exchange.runs.allSatisfy { !exchange.isOutdated($0) })
        var withAnotherSheet = exchange.workbook
        let otherID = try withAnotherSheet.addSheet(name: "Other")
        let alternative = try SessionCommands.execute("AAMODEL 1 2.", workbook: withAnotherSheet, sheetID: otherID,
                                                      availableModels: exchange.runs)
        XCTAssertNil(alternative.issue)
        XCTAssertEqual(alternative.reports.first?.worksheetID, report.worksheetID)
        XCTAssertTrue(alternative.workbook.sheets[0].columns.contains { $0.name == "Fits_2" })
    }

    func testSeasonalSearchAndBoxCoxStorage() throws {
        let workbook = try sample("AirPassengers")
        let run = try SessionCommands.execute("""
            ATARIMA 'Number of Passengers';
              BMODEL 1 0 2 0 2;
              SEASON 12 1 0 1 0 1;
              BOXCOX;
              LULIMITS -1 2;
              FORECAST 3;
              GTSERIES 'Date';
              SBCSERIES 'Log';
              SOFORECAST 'Original';
              SOLULIMITS 'Original low' 'Original high';
              SSEFORECAST 'Forecast SE'.
            """, workbook: workbook, sheetID: workbook.sheets[0].id)
        if let issue = run.issue { return XCTFail(issue) }
        let report = try XCTUnwrap(run.reports.first)
        let result = try XCTUnwrap(report.automaticARIMA)
        let model = try XCTUnwrap(report.arima)
        let box = try XCTUnwrap(result.boxCox)
        XCTAssertEqual(box.lambda, 0)
        XCTAssertEqual(try XCTUnwrap(box.optimal), -0.144439, accuracy: 0.001)
        XCTAssertEqual(model.options.orders, ARIMA.Orders(ar: 0, difference: 1, ma: 1, seasonalAR: 1, seasonalDifference: 1, period: 12))
        XCTAssertEqual(model.forecasts.map(\.period), [109, 110, 111])
        XCTAssertEqual(result.selected.logLikelihood, 243.477, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(box.forecasts.last?.value), 20_826_702, accuracy: 7_000)
        XCTAssertEqual(run.worksheet.columns.first(where: { $0.name == "Original low" })?.sampleNumbers.count, 3)
        XCTAssertEqual(run.worksheet.columns.first(where: { $0.name == "Log" })?.sampleNumbers.count, 108)
        let project = SigmaProject(workbook: run.workbook, runs: run.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: file) }
        try MinitabProjectWriting.encode(project).write(to: file)
        let exchange = try WorkbookReading.openProject(file)
        let reopened = try XCTUnwrap(exchange.runs.first { $0.automaticARIMA != nil })
        XCTAssertEqual(reopened.automaticARIMA, result)
        XCTAssertEqual(reopened.arima, model)
        XCTAssertEqual(reopened.metrics, report.metrics)
        XCTAssertEqual(reopened.minitabSourceColumns, [
            try XCTUnwrap(workbook.sheets[0].columns.first { $0.name == "Number of Passengers" }).id,
            try XCTUnwrap(workbook.sheets[0].columns.first { $0.name == "Date" }).id
        ])
        XCTAssertFalse(exchange.isOutdated(reopened))
    }

    func testRandomWalkConfidenceAndForecastOrigin() throws {
        let values: [Cell] = [.missing, .number(10), .number(12), .number(11), .number(15), .number(13), .number(16), .number(20), .missing]
        let series = Column(id: "C1", name: "Series", kind: .numeric, values: values, storedRowCount: values.count)
        let workbook = Workbook(name: "Data", sheets: [Worksheet(id: 1, name: "Data", rowCount: values.count, columns: [series])])
        let run = try SessionCommands.execute("""
            ATARIMA C1;
              BMODEL 1 0 0 0 0;
              CONSTANT;
              BIC;
              FORECAST 5 2;
              CONFIDENCE 90;
              NODEFAULT;
              TFORECAST.
            """, workbook: workbook, sheetID: 1)
        XCTAssertNil(run.issue)
        let model = try XCTUnwrap(run.reports.first?.arima)
        XCTAssertEqual(model.origin, 6)
        XCTAssertEqual(model.forecasts.map(\.period), [7, 8])
        XCTAssertEqual(try XCTUnwrap(model.forecasts.first?.value), 13.75, accuracy: 1e-10)
        let variance = [2.0, -1, 4, -2].map { pow($0 - 0.75, 2) }.reduce(0, +) / 3
        XCTAssertEqual(try XCTUnwrap(model.forecastStandardErrors?.first), sqrt(variance), accuracy: 1e-10)
        XCTAssertEqual(try XCTUnwrap(model.forecasts.first?.lower), 13.75 - 1.64485362695 * sqrt(variance), accuracy: 1e-8)
        XCTAssertEqual(run.reports.first?.metrics, [])
        XCTAssertThrowsError(try ARIMA.fit(series, options: .init(orders: .init(ar: 0, difference: 1))))
    }

    private func sample(_ name: String) throws -> Workbook {
        let root = ProcessInfo.processInfo.environment["MINITAB_AUTO_ARIMA_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/automatic-arima"
        let url = URL(fileURLWithPath: root).appendingPathComponent("\(name).MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide \(name).MWX.") }
        return try WorkbookReading.read(url)
    }
}
