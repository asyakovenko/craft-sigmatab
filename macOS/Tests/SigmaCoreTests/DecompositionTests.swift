import XCTest
@testable import SigmaCore

final class DecompositionTests: XCTestCase {
    func testPublishedGolfSalesAnalysisAndStorage() throws {
        let directory = ProcessInfo.processInfo.environment["MINITAB_DECOMP_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/decomposition"
        let file = URL(fileURLWithPath: directory).appendingPathComponent("GolfDriverSales.MWX")
        guard FileManager.default.fileExists(atPath: file.path) else { throw XCTSkip("Provide GolfDriverSales.MWX.") }
        let workbook = try WorkbookReading.read(file)
        let run = try execute("""
            DECOMP 'Sales' 12;
              ADDITIVE;
              FORECASTS 6;
              MONTH;
              YEAR;
              START 1 2022;
              TRENDS 'Тренд';
              DETREND 'Без тренда';
              SEASONALS 'Сезон';
              DESEASONALS 'Без сезонности';
              FITS 'Оценки';
              RESIDUALS 'Остатки';
              FSTORE 'Прогноз';
              GFOURPACK;
              BRIEF 2.
            """, workbook)
        if let issue = run.issue { return XCTFail(issue) }
        let report = try XCTUnwrap(run.reports.first)
        let decomposition = try XCTUnwrap(report.decomposition)
        XCTAssertEqual(decomposition.options.timeAxis.scale?.labels(for: 49), ["1", "2026"])
        XCTAssertEqual(decomposition.intercept, 173.063829787234, accuracy: 1e-9)
        XCTAssertEqual(decomposition.slope, 2.111340280793166, accuracy: 1e-9)
        XCTAssertEqual(decomposition.diagnostics?.normal?.count, 48)
        XCTAssertEqual(decomposition.seasons.reduce(0) { $0 + $1.variation }, 100, accuracy: 1e-9)
        let metrics = Dictionary(uniqueKeysWithValues: report.metrics.map { ($0.name, $0.value) })
        for (name, expected) in [("MAPE (%)", 7.265), ("MAD", 16.621), ("MSD", 518.119)] {
            XCTAssertEqual(try XCTUnwrap(metrics[name]), expected, accuracy: 0.0005)
        }
        let sheet = run.worksheet
        guard let seasonal = sheet.columns.first(where: { $0.name == "Сезон" }),
              let forecast = sheet.columns.first(where: { $0.name == "Прогноз" }) else {
            return XCTFail("DECOMP should write both output columns.")
        }
        let indices = [-42.8472, -32.2639, -25.4306, -18.5972, -1.3056, 47.3194, 84.1111,
                       30.5278, 23.2361, 4.1111, -22.8472, -46.0139]
        XCTAssertEqual(seasonal.sampleNumbers.count, 48)
        XCTAssertEqual(forecast.sampleNumbers.count, 6)
        for (value, expected) in zip(seasonal.sampleNumbers, indices) {
            XCTAssertEqual(try XCTUnwrap(value), expected, accuracy: 0.00005)
        }
        for (value, expected) in zip(forecast.sampleNumbers, [233.672, 246.367, 255.312, 264.256, 283.659, 334.396]) {
            XCTAssertEqual(try XCTUnwrap(value), expected, accuracy: 0.0005)
        }
        let project = SigmaProject(workbook: run.workbook, runs: run.reports)
        let restored = try SigmaProject.decode(project.encode())
        XCTAssertEqual(restored, project)
        XCTAssertFalse(restored.isOutdated(report))

        let exchange = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: exchange) }
        try MinitabProjectWriting.encode(project).write(to: exchange)
        let imported = try WorkbookReading.openProject(exchange)
        let saved = try XCTUnwrap(imported.runs.first { $0.decomposition != nil })
        XCTAssertEqual(saved.decomposition, decomposition)
        XCTAssertEqual(saved.metrics, report.metrics)
        XCTAssertEqual(saved.parameters, report.parameters)
        XCTAssertEqual(saved.minitabSourceColumns, ["C1"])
        XCTAssertTrue(saved.minitabCommandLines?.contains { $0.contains("FORECASTS 6") } == true)
        XCTAssertFalse(imported.isOutdated(saved))

        var changed = imported
        try changed.workbook.sheets[0].editCell(row: 0, columnID: "C1", text: "999")
        try MinitabProjectWriting.encode(changed).write(to: exchange, options: .atomic)
        let historical = try WorkbookReading.openProject(exchange)
        let old = try XCTUnwrap(historical.runs.first { $0.decomposition != nil })
        XCTAssertEqual(old.decomposition, decomposition)
        XCTAssertTrue(historical.isOutdated(old))
    }

    func testMultiplicativeSeasonOnlyAndFirstPhase() throws {
        let values = [80.0, 100, 120, 80, 100, 120, 80, 100, 120]
        let workbook = makeSeries(values.map(Optional.some))
        let run = try execute("""
            DECOMP C1 3;
              NOTREND;
              FIRST 2;
              FORECASTS 4;
              TRENDS 'Уровень';
              SEASONALS 'Сезон';
              FSTORE 'Прогноз';
              BRIEF 0.
            """, workbook)
        if let issue = run.issue { return XCTFail(issue) }
        let columns = run.worksheet.columns
        XCTAssertTrue(run.reports.isEmpty)
        XCTAssertEqual(columns.count, 4)
        guard columns.count == 4 else { return }
        for value in columns[1].sampleNumbers { XCTAssertEqual(try XCTUnwrap(value), 100, accuracy: 1e-12) }
        for (value, expected) in zip(columns[2].sampleNumbers, [0.8, 1.0, 1.2]) {
            XCTAssertEqual(try XCTUnwrap(value), expected, accuracy: 1e-12)
        }
        for (value, expected) in zip(columns[3].sampleNumbers, [80.0, 100, 120, 80]) {
            XCTAssertEqual(try XCTUnwrap(value), expected, accuracy: 1e-12)
        }
    }

    func testOddCycleMissingPeriodsAndHistoricalForecast() throws {
        let offsets = [-4.0, 1, 3]
        let values: [Double?] = (0..<18).map { row in
            if row == 3 { return nil }
            let trend = 25.0 + Double(row) * 2
            return trend + offsets[row % 3]
        }
        let history = makeSeries(values)
        let changed = makeSeries(values + [10, 12, 35, 27, 39, 5])
        let fromEnd = try execute("""
            DECOMP C1 3;
              ADDITIVE;
              FIRST 2;
              FORECASTS 3.
            """, history)
        let fromOrigin = try execute("""
            DECOMP C1 3;
              ADDITIVE;
              FIRST 2;
              FORECASTS 3;
              ORIGIN 18.
            """, changed)
        if let issue = fromEnd.issue ?? fromOrigin.issue { return XCTFail(issue) }
        let baseline = try XCTUnwrap(fromEnd.reports.first?.decomposition)
        let test = try XCTUnwrap(fromOrigin.reports.first?.decomposition)
        XCTAssertEqual(baseline.forecasts, test.forecasts)
        XCTAssertNotEqual(baseline.slope, test.slope)
        XCTAssertNil(test.adjusted[3])
        XCTAssertNil(test.residuals[3])
        XCTAssertEqual(test.seasons.first?.id, 1)
        XCTAssertEqual(test.options.phase(for: 3), 1)
    }

    func testInvalidRequestsLeaveWorksheetUnchanged() throws {
        let workbook = makeSeries([5, 3, 6, 12, 19, 7, 3, 5, 9, 8, 6, 5])
        for command in [
            "DECOMP C1 0", "DECOMP C1 7",
            "DECOMP C1 3;\nFIRST 4;\nFITS C2.",
            "DECOMP C1 3;\nFSTORE C2.",
            "DECOMP C1 3;\nFITS C2;\nTRENDS C2."
        ] {
            let result = try execute(command, workbook)
            XCTAssertNotNil(result.issue, command)
            XCTAssertEqual(result.workbook, workbook)
        }
    }

    private func makeSeries(_ values: [Double?]) -> Workbook {
        let column = Column(id: "C1", name: "Series", kind: .numeric,
                            values: values.map { $0.map(Cell.number) ?? .missing })
        return Workbook(name: "Series", sheets: [Worksheet(id: 1, name: "Series", rowCount: values.count, columns: [column])])
    }

    private func execute(_ command: String, _ workbook: Workbook) throws -> SessionCommands.Result {
        try SessionCommands.execute(command, workbook: workbook, sheetID: workbook.sheets[0].id)
    }
}
