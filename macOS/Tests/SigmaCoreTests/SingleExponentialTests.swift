import XCTest
@testable import SigmaCore

final class SingleExponentialTests: XCTestCase {
    func testPublishedOptimalToothpasteForecast() throws {
        let directory = ProcessInfo.processInfo.environment["MINITAB_SES_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/single-exponential-smoothing"
        let url = URL(fileURLWithPath: directory).appendingPathComponent("ToothpasteSales.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide ToothpasteSales.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let result = try execute("""
            SES 'Sales';
              FORECASTS 6;
              GFOURPACK;
              GVARIABLE C2;
              FITS C3;
              SMOOTHED C4;
              RESIDUALS C5;
              FSTORE C6;
              LOWER C7;
              UPPER C8;
              BRIEF 2.
            """, workbook)
        if let issue = result.issue { return XCTFail(issue) }
        let report = try XCTUnwrap(result.reports.first)
        let smoothing = try XCTUnwrap(report.singleExponential)
        XCTAssertEqual(smoothing.forecasts.map(\.period), Array(102...107))
        XCTAssertEqual(smoothing.diagnostics?.normal?.count, 101)
        XCTAssertTrue(smoothing.diagnostics?.showFits == true && smoothing.diagnostics?.showOrder == true)
        let metric = Dictionary(uniqueKeysWithValues: report.metrics.map { ($0.name, $0.value) })
        XCTAssertEqual(try XCTUnwrap(metric["α"]), 0.951534, accuracy: 0.000002)
        XCTAssertEqual(try XCTUnwrap(metric["MAPE (%)"]), 7.9574, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(metric["MAD"]), 2.5674, accuracy: 0.00005)
        XCTAssertEqual(try XCTUnwrap(metric["MSD"]), 11.3479, accuracy: 0.00005)
        let columns = result.worksheet.columns
        XCTAssertEqual(columns[2].sampleNumbers.count, 101)
        XCTAssertEqual(columns[3].sampleNumbers.count, 101)
        XCTAssertEqual(columns[4].sampleNumbers.count, 101)
        for (index, expected) in [(5, 58.1889), (6, 51.8989), (7, 64.4790)] {
            XCTAssertEqual(columns[index].sampleNumbers.count, 6)
            for value in columns[index].sampleNumbers {
                XCTAssertEqual(try XCTUnwrap(value), expected, accuracy: 0.00005)
            }
        }
        let stored = SigmaProject(workbook: result.workbook, runs: result.reports)
        let reopened = try SigmaProject.decode(stored.encode())
        XCTAssertEqual(reopened, stored)
        XCTAssertFalse(reopened.isOutdated(report))

        let average = try execute("MA 'Sales' 2;\nFORECASTS 6.", result.workbook)
        XCTAssertNil(average.issue)
        let averageReport = try XCTUnwrap(average.reports.first)
        let movingAverage = try XCTUnwrap(averageReport.movingAverage)
        XCTAssertEqual(movingAverage.forecasts.map(\.period), Array(102...107))
        for point in movingAverage.forecasts {
            XCTAssertEqual(point.value, 60, accuracy: 1e-10)
            XCTAssertEqual(point.lower, 52.7109, accuracy: 0.00005)
            XCTAssertEqual(point.upper, 67.2891, accuracy: 0.00005)
        }
        let combined = SigmaProject(workbook: average.workbook, runs: result.reports + average.reports)
        let exchange = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: exchange) }
        try MinitabProjectWriting.encode(combined).write(to: exchange)
        let imported = try WorkbookReading.openProject(exchange)
        XCTAssertEqual(imported.runs.compactMap(\.singleExponential), [smoothing])
        XCTAssertEqual(imported.runs.compactMap(\.movingAverage), [movingAverage])
        let restoredSES = try XCTUnwrap(imported.runs.first { $0.singleExponential != nil })
        let restoredMA = try XCTUnwrap(imported.runs.first { $0.movingAverage != nil })
        XCTAssertEqual(restoredSES.minitabSourceColumns, ["C1", "C2"])
        XCTAssertEqual(restoredMA.minitabSourceColumns, ["C1"])
        XCTAssertEqual(restoredSES.metrics, report.metrics)
        XCTAssertEqual(restoredMA.metrics, averageReport.metrics)
        XCTAssertFalse(imported.isOutdated(restoredSES))
        XCTAssertFalse(imported.isOutdated(restoredMA))
    }

    func testMinitabInitialCountsObservations() throws {
        let data = series([2, 4, 8, 6, 10])
        for (count, expected) in [(2, 3.0), (3, 14.0 / 3)] {
            let result = try execute("SES C1;\nWEIGHT 0.5;\nINITIAL \(count).", data)
            let report = try XCTUnwrap(result.reports.first?.singleExponential)
            XCTAssertEqual(report.initial, expected, accuracy: 1e-12)
        }
    }

    func testSessionSilenceWithExplicitPlotsAndLocalBrief() throws {
        let result = try execute("""
            BRIEF 0.
            SES C1;
              WEIGHT 0.5;
              INITIAL 2;
              FORECASTS 2;
              FSTORE C2;
              SMPLOT;
              GFOURPACK.
            SES C1;
              WEIGHT 0.5;
              BRIEF 2;
              NOPLOT.
            BRIEF 2.
            TREND C1.
            """, series([2, 4, 8, 6, 10]))
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.worksheet.columns.last?.sampleNumbers, [7.90625, 7.90625])
        XCTAssertEqual(result.reports.count, 1)
        XCTAssertNil(result.reports.first?.singleExponential)
    }

    func testManualWeightAndHistoricalOrigin() throws {
        let workbook = series([2, 4, 8, 6, 10])
        let result = try execute("""
            SES C1;
              WEIGHT 0.5;
              INITIAL 8;
              FORECASTS 2;
              ORIGIN 3;
              FITS C2;
              SMOOTHED C3;
              FSTORE C4;
              BRIEF 0.
            """, workbook)
        if let issue = result.issue { return XCTFail(issue) }
        XCTAssertTrue(result.reports.isEmpty)
        let columns = result.worksheet.columns
        XCTAssertEqual(columns[1].sampleNumbers, [6, 4, 4, 6, 6])
        XCTAssertEqual(columns[2].sampleNumbers, [4, 4, 6, 6, 8])
        XCTAssertEqual(columns[3].sampleNumbers, [6, 6])
    }

    func testHistoricalEstimationDoesNotReadLaterObservationsAndSavesCalendar() throws {
        let data = [15.0, 12, 19, 20, 17, 23, 21, 29]
        let a = series(data + [35, 41, 52])
        let b = series(data + [-35, 141, -52])
        let command = """
            SES C1;
              FORECASTS 3;
              ORIGIN 8;
              MONTH;
              YEAR;
              START 10 2024;
              SMPLOT.
            """
        let first = try XCTUnwrap(execute(command, a).reports.first?.singleExponential)
        let second = try XCTUnwrap(execute(command, b).reports.first?.singleExponential)
        XCTAssertNotEqual(first.fits, second.fits)
        XCTAssertEqual(first.forecasts, second.forecasts)
        XCTAssertEqual(first.originWeight, second.originWeight)
        XCTAssertEqual(first.options.timeAxis.scale?.labels(for: 9), ["6", "2025"])
        XCTAssertTrue(first.options.plotSmoothed)
    }

    func testNaiveForecastAndInvalidInputsLeaveSheetIntact() throws {
        let data = series([3, -5, 8, 0, 10, 9, 4])
        let result = try execute("""
            SES C1;
              WEIGHT 1;
              FORECASTS 2;
              NOPLOT.
            """, data)
        let report = try XCTUnwrap(result.reports.first?.singleExponential)
        XCTAssertEqual(report.initial, 25.0 / 6, accuracy: 1e-12)
        XCTAssertEqual(Array(report.fits.dropFirst()), [3, -5, 8, 0, 10, 9])
        XCTAssertEqual(report.forecasts.map(\.value), [4, 4])
        XCTAssertFalse(report.options.showPlot)
        let missing = series([3, nil, 7])
        let invalid = try execute("SES C1;\nFITS C2.", missing)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, missing)
        for subcommand in ["WEIGHT 2.1", "INITIAL 3", "WEIGHT 0.5;\nINITIAL 0", "WEIGHT 0.5;\nINITIAL 1.5", "FITS C2;\nRESIDUALS C2"] {
            let attempt = try execute("SES C1;\n" + subcommand + ".", data)
            XCTAssertNotNil(attempt.issue)
            XCTAssertEqual(attempt.workbook, data)
        }
    }

    private func series(_ values: [Double?]) -> Workbook {
        let column = Column(id: "C1", name: "Series", kind: .numeric, values: values.map { $0.map(Cell.number) ?? .missing })
        return Workbook(name: "Series", sheets: [Worksheet(id: 1, name: "Series", rowCount: values.count, columns: [column])])
    }

    private func execute(_ command: String, _ workbook: Workbook) throws -> SessionCommands.Result {
        try SessionCommands.execute(command, workbook: workbook, sheetID: workbook.sheets[0].id)
    }
}
