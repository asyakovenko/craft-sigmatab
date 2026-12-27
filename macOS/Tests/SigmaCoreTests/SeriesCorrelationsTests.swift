import XCTest
@testable import SigmaCore

final class SeriesCorrelationsTests: XCTestCase {
    func testShippingAutocorrelationAndPartialAutocorrelation() throws {
        let workbook = try sample("Shipping.MWX")
        let series = try XCTUnwrap(workbook.sheets.first?.columns.first)
        let acf = try SeriesCorrelations.fit(.autocorrelation, first: series)
        let pacf = try SeriesCorrelations.fit(.partial, first: series)
        XCTAssertEqual(acf.sampleCount, 107)
        XCTAssertEqual(acf.maxLag, 27)
        XCTAssertEqual(pacf.maxLag, 27)
        XCTAssertEqual(acf.values[0].coefficient, 0.74996354, accuracy: 1e-8)
        XCTAssertEqual(acf.values[1].coefficient, 0.49802943, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(acf.values[0].ljungBox), 61.88490233, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(acf.values[1].ljungBox), 89.43549817, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(acf.values[1].limit), 0.27939003, accuracy: 1e-8)
        XCTAssertEqual(pacf.values[0].coefficient, acf.values[0].coefficient, accuracy: 1e-12)
        XCTAssertEqual(pacf.values[1].coefficient, -0.14721789, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(pacf.values[0].limit), 0.1916649115977353, accuracy: 1e-11)
        let significant = pacf.values.filter { abs($0.coefficient) > ($0.limit ?? 1) }
        XCTAssertEqual(significant.map(\.lag), [1, 13])
        XCTAssertEqual(pacf.values[12].coefficient, -0.2013055821770845, accuracy: 1e-12)
    }

    func testRiverPublishedCrossCorrelationsAndReversedSeries() throws {
        let book = try sample("RiverSediment.MWX")
        let columns = try XCTUnwrap(book.sheets.first).columns
        let cross = try SeriesCorrelations.fit(.cross, first: columns[0], second: columns[1])
        let reversed = try SeriesCorrelations.fit(.cross, first: columns[1], second: columns[0])
        XCTAssertEqual(cross.values.map(\.lag), Array(-13...13))
        let published = [0.088605, -0.094967, -0.044034, 0.002249, -0.075707, -0.129418, -0.211479, 0.274646,
                         0.070625, -0.080266, -0.116391, 0.919857, -0.030654, -0.244537, -0.020511, 0.137672,
                         -0.169664, -0.288815, -0.143804, -0.027369, 0.144552, -0.169233, 0.133472, 0.176201,
                         -0.026856, -0.041351, -0.026638]
        for (index, point) in cross.values.enumerated() {
            XCTAssertEqual(point.coefficient, published[index], accuracy: 0.0000005)
            XCTAssertEqual(point.coefficient, reversed.values[26 - index].coefficient, accuracy: 1e-12)
            XCTAssertNil(point.limit)
        }
        XCTAssertEqual(cross.values.max { abs($0.coefficient) < abs($1.coefficient) }?.lag, -2)
    }

    func testLargeOffsetsPreserveLagProductsAndPartialCorrelations() throws {
        let x = values([0, 2, 2, 2].map { 1e16 + $0 }, id: "C1")
        let y = values([2, 0, 2, 2].map { -1e16 + $0 }, id: "C2")
        // The exact centered vectors are [-3, 1, 1, 1] / 2 and [1, -3, 1, 1] / 2.
        let ac = try SeriesCorrelations.fit(.autocorrelation, first: x, lags: 2)
        let pa = try SeriesCorrelations.fit(.partial, first: x, lags: 2)
        let cr = try SeriesCorrelations.fit(.cross, first: x, second: y, lags: 1)
        XCTAssertEqual(ac.values[0].coefficient, -1.0 / 12, accuracy: 1e-14)
        XCTAssertEqual(pa.values[1].coefficient, -25.0 / 143, accuracy: 1e-14)
        XCTAssertEqual(cr.values[1].coefficient, -1.0 / 3, accuracy: 1e-14)
    }

    func testFFTMatchesDirectProductsAtBothLagSigns() throws {
        let count = 8192
        let x = (0..<count).map { sin(Double($0) / 17) + Double($0 % 5) }
        let y = (0..<count).map { cos(Double($0) / 31) - Double($0 % 7) }
        let fit = try SeriesCorrelations.fit(.cross, first: values(x, id: "C1"), second: values(y, id: "C2"), lags: 4096)
        let acf = try SeriesCorrelations.fit(.autocorrelation, first: values(x, id: "C1"), lags: 4096)
        func centered(_ data: [Double]) -> [Double] {
            let mean = data.reduce(0, +) / Double(data.count)
            return data.map { $0 - mean }
        }
        let a = centered(x), b = centered(y)
        let xx = a.reduce(0.0) { $0 + $1 * $1 }
        let yy = b.reduce(0.0) { $0 + $1 * $1 }
        func sum(_ first: [Double], _ second: [Double], at lag: Int) -> Double {
            (0..<(count - abs(lag))).reduce(0.0) { $0 + first[$1 + max(0, -lag)] * second[$1 + max(0, lag)] }
        }
        for lag in [-4096, -37, -1, 0, 1, 37, 4096] {
            XCTAssertEqual(fit.values[lag + 4096].coefficient, sum(a, b, at: lag) / sqrt(xx * yy), accuracy: 1e-12)
            if lag > 0 { XCTAssertEqual(acf.values[lag - 1].coefficient, sum(a, a, at: lag) / xx, accuracy: 1e-12) }
        }
    }

    func testMPXRetainsAllCorrelationLagsAndHistoricalStatus() throws {
        let book = try sample("Shipping.MWX")
        let sheet = try XCTUnwrap(book.sheets.first)
        let result = try SessionCommands.execute("""
            ACF C1;
              LAGS 90.
            PACF C1;
              LAGS 4.
            CCF 2 C1 C1;
              TITLE 'Оба направления'.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.reports.count, 3)
        var project = SigmaProject(workbook: book, runs: result.reports)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpx")
        defer { try? FileManager.default.removeItem(at: url) }
        for stale in [false, true] {
            if stale { project.workbook.sheets[0].dataRevision = UUID() }
            let file = try MinitabProjectWriting.fileContents(project)
            XCTAssertNil(file.compatibilityWarning)
            try file.data.write(to: url)
            project = try WorkbookReading.openProject(url)
            XCTAssertEqual(project.runs.count, 3)
            let warning = MinitabProjectWriting.graphSummaryWarning(for: project)
            XCTAssertTrue(warning?.contains("ACF, CCF, PACF") == true)
            for (saved, original) in zip(project.runs, result.reports) {
                let report = try XCTUnwrap(saved.seriesCorrelations)
                XCTAssertEqual(report, original.seriesCorrelations)
                XCTAssertEqual(saved.title, original.title)
                XCTAssertEqual(saved.inputs, original.inputs)
                XCTAssertEqual(saved.minitabCommandLines, original.minitabCommandLines)
                XCTAssertEqual(project.isOutdated(saved), stale)
                XCTAssertNil(saved.minitabTables)
                let parts = try ResultOutputExport.prepare(saved, source: stale ? .changed : .current)
                guard case .table(let table) = parts.last else { return XCTFail("Missing lag table") }
                XCTAssertEqual(table.rows.count, report.values.count)
                XCTAssertEqual(table.rows.last?.first?.number, Double(report.maxLag))
                XCTAssertEqual(table.rows.first?[1].number, report.values.first?.coefficient)
                XCTAssertEqual(table.headers.count, report.method == .cross ? 2 : (report.method == .partial ? 4 : 5))
                if report.method == .autocorrelation {
                    XCTAssertEqual(table.rows.count, 90)
                    XCTAssertEqual(table.rows.last?.last?.number, report.values.last?.ljungBox)
                }
                var unrelated = saved
                unrelated.minitabOutputText = ["Extra"]
                XCTAssertThrowsError(try ResultOutputExport.plainText(unrelated))
            }
        }
    }

    func testSessionStorageKeepsReportsCurrentWhenRowsGrow() throws {
        let book = try sample("RiverSediment.MWX")
        let sheet = try XCTUnwrap(book.sheets.first)
        let run = try SessionCommands.execute("""
            CCF 13 C1 C2;
              TITLE 'Два ряда';
              GSAVE 'river.png';
              SCCF C4.
            PACF C1;
              LAGS 4;
              SPACF C5;
              TSTATS C6.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(run.issue)
        XCTAssertEqual(run.reports.count, 2)
        XCTAssertEqual(run.worksheet.rowCount, 27)
        XCTAssertEqual(run.worksheet.columns[3].sampleNumbers[11] ?? 0, 0.9198565879480985, accuracy: 1e-12)
        XCTAssertEqual(run.reports[0].title, "Два ряда")
        XCTAssertEqual(run.graphExports.map(\.path), ["river.png"])
        XCTAssertTrue(run.graphExports[0].correlations == run.reports[0].seriesCorrelations)
        let unsupported = try SessionCommands.execute("CCF C1 C2;\n GSAVE 'river.mgf'.", workbook: book, sheetID: sheet.id)
        XCTAssertTrue(unsupported.graphExports.isEmpty)
        XCTAssertNotNil(unsupported.issue)
        let project = SigmaProject(workbook: run.workbook, runs: run.reports)
        XCTAssertTrue(project.runs.allSatisfy { !project.isOutdated($0) })
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        let rejected = try SessionCommands.execute("ACF C1;\n SACF C4;\n TSTATS C4.", workbook: book, sheetID: sheet.id)
        XCTAssertNotNil(rejected.issue)
        XCTAssertEqual(rejected.workbook, book)
    }

    func testWindowTrimInvalidGapsAndStorageCap() throws {
        let left = Column(id: "C1", name: "X", kind: .numeric, values: [.missing, .number(2), .number(1), .number(4), .number(3)])
        let right = Column(id: "C2", name: "Y", kind: .numeric, values: [.number(8), .number(4), .number(2), .number(1), .missing])
        let aligned = try SeriesCorrelations.fit(.cross, first: left, second: right, lags: 1)
        XCTAssertEqual(aligned.firstRow, 2)
        XCTAssertEqual(aligned.sampleCount, 3)
        var gap = left
        gap.values[2] = .missing
        XCTAssertThrowsError(try SeriesCorrelations.fit(.autocorrelation, first: gap))
        XCTAssertThrowsError(try SeriesCorrelations.fit(.autocorrelation, first: values([2, 2, 2], id: "C1")))
        XCTAssertThrowsError(try SeriesCorrelations.fit(.autocorrelation, first: left, lags: 4))
        XCTAssertThrowsError(try SeriesCorrelations.fit(.autocorrelation, first: left, cancellation: { throw CancellationError() }))
        let long = values((0..<200).map { sin(Double($0)) }, id: "C1")
        let fit = try SeriesCorrelations.fit(.autocorrelation, first: long, lags: 90)
        XCTAssertEqual(fit.values.count, 90)
        XCTAssertEqual(fit.output(.coefficient).values.count, 75)
        XCTAssertEqual(fit.output(.ljungBox).values.count, 75)
    }

    private func values(_ values: [Double], id: String) -> Column {
        Column(id: id, name: id, kind: .numeric, values: values.map(Cell.number))
    }

    private func sample(_ filename: String) throws -> Workbook {
        guard let folder = ProcessInfo.processInfo.environment["MINITAB_SERIES_SAMPLES"] else {
            throw XCTSkip("MINITAB_SERIES_SAMPLES is not set")
        }
        return try WorkbookReading.read(URL(fileURLWithPath: folder).appendingPathComponent(filename))
    }
}
