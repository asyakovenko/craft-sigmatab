import XCTest
@testable import SigmaCore

final class DoubleExponentialTests: XCTestCase {
    func testPublishedWorksheetWithManualWeightsAndEightStoredOutputs() throws {
        let directory = ProcessInfo.processInfo.environment["MINITAB_DES_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/double-exponential-smoothing"
        let url = URL(fileURLWithPath: directory).appendingPathComponent("ComputerSales.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide ComputerSales.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let run = try execute("""
            DES 'Computer Sales';
              WEIGHTS .6 .2;
              FORECASTS 6;
              GFOURPACK;
              GVARIABLE C2;
              SMOOTHED C3;
              LEVEL C4;
              TREND C5;
              FITS C6;
              RESIDUALS C7;
              FSTORE C8;
              LOWER C9;
              UPPER C10;
              BRIEF 2.
            """, workbook)
        if let issue = run.issue { return XCTFail(issue) }
        XCTAssertEqual(run.worksheet.columns.count, 10)
        guard run.worksheet.columns.count == 10 else { return }
        let vectors = run.worksheet.columns.map(\.sampleNumbers)
        XCTAssertEqual(vectors[2], vectors[3])
        XCTAssertEqual(try XCTUnwrap(vectors[3].first ?? nil), 198728.3493333333, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(vectors[4].first ?? nil), 7220.5134608696, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(vectors[5].first ?? nil), 204320.8733333332, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(vectors[6].first ?? nil), -9320.8733333332, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(vectors[7].last ?? nil), 404577.7898900104, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(vectors[8].last ?? nil), 273507.3785452397, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(vectors[9].last ?? nil), 535648.2012347811, accuracy: 1e-5)
        let project = SigmaProject(workbook: run.workbook, runs: run.reports)
        let reloaded = try SigmaProject.decode(project.encode())
        XCTAssertEqual(reloaded, project)
        XCTAssertFalse(reloaded.isOutdated(try XCTUnwrap(reloaded.runs.first)))

        let exchange = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: exchange) }
        try MinitabProjectWriting.encode(project).write(to: exchange)
        let imported = try WorkbookReading.openProject(exchange)
        let source = try XCTUnwrap(run.reports.first)
        let report = try XCTUnwrap(imported.runs.first { $0.doubleExponential != nil })
        XCTAssertEqual(report.doubleExponential, source.doubleExponential)
        XCTAssertEqual(report.metrics, source.metrics)
        XCTAssertEqual(report.parameters, source.parameters)
        XCTAssertEqual(report.minitabSourceColumns, ["C1", "C2"])
        XCTAssertTrue(report.minitabCommandLines?.contains { $0.contains("FORECASTS 6") } == true)
        XCTAssertFalse(imported.isOutdated(report))

        var changed = imported
        try changed.workbook.sheets[0].editCell(row: 0, columnID: "C1", text: "1")
        try MinitabProjectWriting.encode(changed).write(to: exchange, options: .atomic)
        let historical = try WorkbookReading.openProject(exchange)
        let old = try XCTUnwrap(historical.runs.first { $0.doubleExponential != nil })
        XCTAssertEqual(old.doubleExponential, source.doubleExponential)
        XCTAssertTrue(historical.isOutdated(old))
    }

    func testPublishedComputerSalesAutomaticWeightsAndForecast() throws {
        let directory = ProcessInfo.processInfo.environment["MINITAB_DES_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/double-exponential-smoothing"
        let url = URL(fileURLWithPath: directory).appendingPathComponent("ComputerSales.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide ComputerSales.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let run = try execute("DES C1;\nFORECASTS 6.", workbook)
        XCTAssertNil(run.issue)
        let result = try XCTUnwrap(run.reports.first?.doubleExponential)
        XCTAssertEqual(result.weights.level, 0.5994088101928138, accuracy: 1e-11)
        XCTAssertEqual(result.weights.trend, 0.1309210501879372, accuracy: 1e-11)
        XCTAssertEqual(result.forecasts.map(\.period), Array(25...30))
        XCTAssertEqual(try XCTUnwrap(result.fits[0]), 183723.68, accuracy: 150)
        XCTAssertEqual(try XCTUnwrap(result.fits[1]), 188817.67, accuracy: 150)
        XCTAssertEqual(try XCTUnwrap(result.fits[0]) + XCTUnwrap(result.residuals[0]), 195000, accuracy: 1e-7)
        XCTAssertEqual(try XCTUnwrap(result.level[0]) + XCTUnwrap(result.trend[0]),
                       try XCTUnwrap(result.fits[1]), accuracy: 1e-7)

        let column = try XCTUnwrap(workbook.sheets.first?.columns.first)
        var arima = ARIMA.Options(orders: .init(ar: 0, difference: 2, ma: 2))
        arima.horizon = 6
        let equivalent = try ARIMA.fit(column, options: arima)
        XCTAssertTrue(equivalent.converged)
        XCTAssertEqual(equivalent.iterations.count, 15)
        let reducedStep = try XCTUnwrap(equivalent.iterations.dropFirst(3).first)
        XCTAssertEqual(reducedStep.parameters[0], 0.47499167337594417, accuracy: 1e-11)
        XCTAssertEqual(reducedStep.parameters[1], 0.3784879836117613, accuracy: 1e-11)
        XCTAssertEqual(reducedStep.sse, 36_306_912_662.849236, accuracy: 0.001)
        let vendor = [(387788.0, 324546.0, 451030.0), (393620, 318188, 469051),
                      (399452, 310644, 488260), (405284, 302374, 508193),
                      (411116, 293640, 528591), (416948, 284595, 549300)]
        for (index, forecast) in result.forecasts.enumerated() {
            XCTAssertEqual(forecast.value, equivalent.forecasts[index].value, accuracy: 1e-5)
            XCTAssertEqual(forecast.value.rounded(), vendor[index].0)
            XCTAssertEqual(forecast.lower.rounded(), vendor[index].1)
            XCTAssertEqual(forecast.upper.rounded(), vendor[index].2)
        }
        XCTAssertEqual(result.mad.rounded(), 25814)
        XCTAssertEqual(result.msd.rounded(), 1027385418)

        let software = try XCTUnwrap(workbook.sheets.first?.columns.dropFirst().first)
        let limited = try ARIMA.fit(software, options: arima)
        XCTAssertFalse(limited.converged)
        XCTAssertEqual(limited.iterations.count, 26)
        XCTAssertEqual(limited.coefficients[0].value, 1.2903310067561296, accuracy: 1e-11)
        XCTAssertEqual(limited.coefficients[1].value, -0.37012455613245, accuracy: 1e-11)
    }

    func testExactLinearSeriesAndNoLeakageFromAfterOrigin() throws {
        let make: ([Double]) -> Workbook = { values in
            let column = Column(id: "C1", name: "Demand", kind: .numeric, values: values.map(Cell.number))
            return Workbook(name: "Demand", sheets: [Worksheet(id: 1, name: "Demand", rowCount: values.count, columns: [column])])
        }
        let initial = (1...10).map { 3 * Double($0) + 10 }
        let a = make(initial + [91, 12, 72])
        let b = make(initial + [4, -12, 340])
        let cmd = """
            DES C1;
              FORECASTS 3;
              ORIGIN 10;
              FSTORE C2.
            """
        let first = try execute(cmd, a)
        let second = try execute(cmd, b)
        if let issue = first.issue ?? second.issue { return XCTFail(issue) }
        for run in [first, second] {
            let output = try XCTUnwrap(run.worksheet.columns.last)
            for (actual, expected) in zip(output.sampleNumbers, [43.0, 46, 49]) {
                XCTAssertEqual(try XCTUnwrap(actual), expected, accuracy: 1e-9)
            }
        }
    }

    func testEqualRootsAndRejectsUnstableWeightsBeforeStorage() throws {
        let column = Column(id: "C1", name: "Demand", kind: .numeric, values: [10, 18, 19, 25, 20, 29].map(Cell.number))
        let workbook = Workbook(name: "Demand", sheets: [Worksheet(id: 1, name: "Demand", rowCount: 6, columns: [column])])
        let brown = try execute("""
            DES C1;
              WEIGHT .75 .3333333333333333;
              FORECASTS 4.
            """, workbook)
        XCTAssertNil(brown.issue)
        let report = try XCTUnwrap(brown.reports.first)
        XCTAssertTrue(report.parameters.contains("Метод Брауна"))
        let forecast = try XCTUnwrap(report.doubleExponential).forecasts
        let widths = forecast.map { $0.upper - $0.lower }
        XCTAssertEqual(widths, widths.sorted())
        XCTAssertNotEqual(widths.first, widths.last)

        let unstable = try execute("""
            DES C1;
              WEIGHTS 1.5 1;
              LEVEL C2.
            """, workbook)
        XCTAssertNotNil(unstable.issue)
        XCTAssertEqual(unstable.workbook, workbook)
    }

    private func execute(_ cmd: String, _ workbook: Workbook) throws -> SessionCommands.Result {
        try SessionCommands.execute(cmd, workbook: workbook, sheetID: workbook.sheets[0].id)
    }
}
