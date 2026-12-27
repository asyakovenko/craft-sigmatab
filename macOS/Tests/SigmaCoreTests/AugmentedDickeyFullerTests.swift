import XCTest
@testable import SigmaCore

final class AugmentedDickeyFullerTests: XCTestCase {
    func testMPXRetainsUnitRootDecisionAndBoxCoxSeries() throws {
        let workbook = try sample()
        let sheet = workbook.sheets[0]
        let result = try SessionCommands.execute("""
            TBOXCOX 'Sales';
              LAMBDA 0;
              TMETHOD;
              GTSPLOT;
              STORE 'Logged'.
            ADF 'Logged';
              SLEVEL 0.02;
              TTEST;
              GDPLOT.
            ADF 'Sales';
              TMETHOD;
              GPLOT.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 3)
        guard result.reports.count == 3 else { return }
        let adf = try XCTUnwrap(result.reports[1].adf)
        XCTAssertNil(adf.criticalValue)
        XCTAssertEqual(adf.plots.map(\.series), [.differenced])
        var project = SigmaProject(workbook: result.workbook, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            let warning = MinitabProjectWriting.graphSummaryWarning(for: project)
            XCTAssertTrue(warning?.contains("ADF") == true && warning?.contains("TBOXCOX") == true)
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.count, 3)
            for (saved, original) in zip(project.runs, result.reports) {
                XCTAssertEqual(saved.adf, original.adf)
                XCTAssertEqual(saved.boxCoxTimeSeries, original.boxCoxTimeSeries)
                XCTAssertEqual(saved.inputs, original.inputs)
                XCTAssertEqual(project.isOutdated(saved), stale)
                XCTAssertNil(saved.minitabTables)
                let text = try ResultOutputExport.plainText(saved)
                if let test = original.adf {
                    XCTAssertEqual(text.contains("Выбранный лаг"), test.options.showMethod)
                    XCTAssertEqual(text.contains("p-значение"), test.options.showTest)
                    XCTAssertFalse(text.contains("Критическое значение"))
                } else {
                    XCTAssertTrue(text.contains("Заданное λ"))
                }
            }
        }
    }

    func testPublishedShampooOutletAndProjectRoundTrip() throws {
        let workbook = try sample()
        let sheet = workbook.sheets[0]
        let response = try SessionCommands.execute("ADF 'Sales'.", workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(response.issue)
        XCTAssertEqual(response.workbook, workbook)
        let result = try XCTUnwrap(response.reports.first?.adf)
        XCTAssertEqual(result.maximumLag, 9)
        XCTAssertEqual(result.selectedLag, 4)
        XCTAssertEqual(result.sampleCount, 36)
        XCTAssertEqual(result.regressionRows, 31)
        XCTAssertEqual(result.statistic, 2.290453610880801, accuracy: 1e-10)
        XCTAssertEqual(result.pValue, 0.9989490389918229, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(result.criticalValue), -2.960525341210433, accuracy: 1e-12)
        XCTAssertEqual(result.rejectUnitRoot, false)
        XCTAssertEqual(result.plots.map(\.series), [.original, .differenced])
        XCTAssertEqual(result.plots.map { $0.seriesPlot.rowCount }, [36, 35])
        XCTAssertEqual(result.plots.map { $0.autocorrelation?.values[0].coefficient ?? 0 }.map { ($0 * 100).rounded() }, [66, -72])
        let project = SigmaProject(workbook: response.workbook, runs: response.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testAllSelectionModesAndDeterministicTerms() throws {
        let workbook = try sample()
        let sheet = workbook.sheets[0]
        let series = try XCTUnwrap(sheet.columns.first { $0.name == "Sales" })
        let settings: [(AugmentedDickeyFuller.Criterion, AugmentedDickeyFuller.Terms, Double, Int, Double)] = [
            (.bic, .linear, 0.10, 0, -6.287011642202526),
            (.fixed, .quadratic, 0.01, 9, -7.867284519331946),
            (.aic, .none, 0.05, 4, 4.124698534663795),
            (.tStatistic, .constant, 0.05, 4, 2.290453610880801),
            (.tStatistic, .constant, 0.02, 4, 2.290453610880801),
        ]
        for (criterion, terms, alpha, lag, statistic) in settings {
            let options = AugmentedDickeyFuller.Options(maximumLag: 9, criterion: criterion, terms: terms,
                                                       significance: alpha, plots: [])
            let result = try AugmentedDickeyFuller.test(series, options: options)
            XCTAssertEqual(result.selectedLag, lag)
            XCTAssertEqual(result.statistic, statistic, accuracy: 1e-10)
            XCTAssertEqual(result.criticalValue == nil, alpha == 0.02)
            XCTAssertEqual(result.rejectUnitRoot, terms == .linear || terms == .quadratic)
        }
        let command = try SessionCommands.execute("""
            ADF C2;
              MAXLAG 9;
              AUTOLAG 2;
              ATERMS 2;
              SLEVEL 0.1;
              TTEST;
              GDPLOT.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(command.issue)
        let result = try XCTUnwrap(command.reports.first?.adf)
        XCTAssertEqual(result.selectedLag, 0)
        XCTAssertFalse(result.options.showMethod)
        XCTAssertTrue(result.options.showTest)
        XCTAssertEqual(result.plots.map(\.series), [.differenced])
    }

    func testMissingSeriesBoundariesAndInvalidInput() throws {
        let workbook = try sample()
        let series = try XCTUnwrap(workbook.sheets[0].columns.first { $0.name == "Sales" })
        var offset = series
        offset.values = [.missing, .missing] + offset.values + [.missing]
        let result = try AugmentedDickeyFuller.test(offset)
        XCTAssertEqual(result.firstRow, 3)
        XCTAssertEqual(result.sampleCount, 36)
        XCTAssertEqual(result.plots[1].autocorrelation?.firstRow, 4)
        offset.values[18] = .missing
        XCTAssertThrowsError(try AugmentedDickeyFuller.test(offset))
        XCTAssertThrowsError(try AugmentedDickeyFuller.test(series, options: .init(maximumLag: 16)))
        var constant = series
        constant.values = Array(repeating: .number(12), count: 36)
        XCTAssertThrowsError(try AugmentedDickeyFuller.test(constant))
        XCTAssertThrowsError(try AugmentedDickeyFuller.test(series, cancellation: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    private func sample() throws -> Workbook {
        let root = ProcessInfo.processInfo.environment["MINITAB_AUTO_ARIMA_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/automatic-arima"
        let url = URL(fileURLWithPath: root).appendingPathComponent("ShampooSales.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide ShampooSales.MWX.") }
        return try WorkbookReading.read(url)
    }
}
