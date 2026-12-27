import XCTest
@testable import SigmaCore

final class TimeSeriesBoxCoxTests: XCTestCase {
    func testEqualBlockSpreadsKeepIdentityAtDifferentLevels() throws {
        for exponent in [-900, 0, 900] {
            let base = Double(sign: .plus, exponent: exponent, significand: 1)
            let other = 1.25 * base
            let values = [base, base.nextUp, other, other.nextUp]
            let column = Column(id: "C1", name: "Time", kind: .numeric, values: values.map(Cell.number))
            let result = try TimeSeriesBoxCox.fit(column, options: .init(period: 2, showPlots: false))
            XCTAssertEqual(try XCTUnwrap(result.optimal), 1, accuracy: 1e-7)
            XCTAssertEqual(result.lambda, 1)
            XCTAssertNil(result.transformed)
        }
    }

    func testTwoBlocksResolveLambdaBeforeRoundingAndRespectCancellation() throws {
        let step = 100 * Double.ulpOfOne
        let pairs: [Double?] = [1.0, 1 + step, 4, 4 + 8 * step]
        // The spread ratio is exactly 8, but the ratio of means is slightly greater than 4.
        let result = try TimeSeriesBoxCox.optimal(pairs, period: 2, lower: -1, upper: 2, cancellation: {})
        XCTAssertGreaterThan(result.estimate, -0.5)
        XCTAssertEqual(TimeSeriesBoxCox.rounded(result.estimate), 0)
        var calls = 0
        XCTAssertThrowsError(try TimeSeriesBoxCox.optimal(pairs, period: 2, lower: -1, upper: 2) {
            calls += 1
            if calls == 2 { throw CancellationError() }
        }) { XCTAssertTrue($0 is CancellationError) }
    }

    func testPublishedAirPassengersInSessionAndProject() throws {
        let root = ProcessInfo.processInfo.environment["MINITAB_AUTO_ARIMA_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/automatic-arima"
        let url = URL(fileURLWithPath: root).appendingPathComponent("AirPassengers.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide AirPassengers.MWX.") }
        let workbook = try WorkbookReading.read(url)
        let sheet = workbook.sheets[0]
        let result = try SessionCommands.execute("""
            TBOXCOX 'Number of Passengers';
              PERIOD 12;
              TMETHOD;
              GTSPLOT 'Date';
              STORE 'Transformed'.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(result.issue)
        let report = try XCTUnwrap(result.reports.first?.boxCoxTimeSeries)
        XCTAssertEqual(try XCTUnwrap(report.optimal), -0.144439, accuracy: 0.0000005)
        XCTAssertEqual(report.lambda, 0)
        XCTAssertEqual(report.usedBlocks, 9)
        XCTAssertEqual(report.sampleCount, 108)
        XCTAssertEqual(report.plot?.series.count, 2)
        XCTAssertEqual(report.plot?.options.timeAxis.scale?.titles, ["Date"])
        let original = try XCTUnwrap(sheet.columns.first { $0.name == "Number of Passengers" })
        let output = try XCTUnwrap(result.worksheet.columns.first { $0.name == "Transformed" })
        XCTAssertEqual(output.sampleNumbers, original.sampleNumbers.map { $0.map(log) })
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
        XCTAssertFalse(project.isOutdated(try XCTUnwrap(result.reports.first)))
    }

    func testLeadingPartialBlockAndInteriorMissingValuesKeepRowPositions() throws {
        let values: [Double?] = [nil, 30, 2, 4, 6, 3, nil, 9, 4, 8, 12, nil, nil, nil]
        let source = Column(id: "C1", name: "Demand", kind: .numeric,
                            values: values.map { $0.map(Cell.number) ?? .missing }, storedRowCount: values.count)
        let result = try TimeSeriesBoxCox.fit(source, options: .init(period: 3, mode: .automatic(lower: 0.30, upper: 0.36)))
        XCTAssertEqual(result.firstRow, 2)
        XCTAssertEqual(result.sampleCount, 9)
        XCTAssertEqual(result.usedBlocks, 2)
        XCTAssertEqual(try XCTUnwrap(result.optimal), 0.30, accuracy: 0.000001)
        XCTAssertEqual(result.lambda, 0.5)
        let output = try XCTUnwrap(result.transformed)
        XCTAssertEqual(output.sampleNumbers, values.map { $0.map { pow($0, 0.5) } })
        XCTAssertEqual(result.plot?.rowCount, values.count)
        XCTAssertTrue(result.plot?.options.preserveGaps == true)

        var shifted = source
        shifted.values.removeLast(2)
        shifted.storedRowCount = shifted.values.count
        XCTAssertThrowsError(try TimeSeriesBoxCox.fit(shifted, options: .init(period: 3)))
        var incomplete = source
        incomplete.values[3] = .missing
        XCTAssertThrowsError(try TimeSeriesBoxCox.fit(incomplete, options: .init(period: 3)))
        let fixed = try TimeSeriesBoxCox.fit(incomplete, options: .init(period: 3, mode: .fixed(-1), showPlots: false))
        XCTAssertEqual(fixed.transformed?.sampleNumbers[2], -0.5)
        XCTAssertNil(fixed.plot)
        XCTAssertNil(fixed.optimal)
    }

    func testIdentityAndConflictingClausesDoNotWriteAColumn() throws {
        let sheet = Worksheet(id: 1, name: "Orders", rowCount: 4, columns: [
            Column(id: "C1", name: "Demand", kind: .numeric, values: [2, 5, 4, 12].map(Cell.number)),
        ])
        let workbook = Workbook(name: "Orders", sheets: [sheet])
        let identity = try SessionCommands.execute("""
            TBOXCOX C1;
              LAMBDA 1;
              GTSPLOT;
              STORE C3.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(identity.issue)
        XCTAssertEqual(identity.workbook, workbook)
        XCTAssertEqual(identity.reports.first?.boxCoxTimeSeries?.plot?.series.count, 1)
        XCTAssertNil(identity.reports.first?.boxCoxTimeSeries?.transformed)
        let invalid = try SessionCommands.execute("""
            TBOXCOX C1;
              STORE C3;
              LAMBDA 0;
              LULIMITS -1 2.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, workbook)
        XCTAssertTrue(invalid.reports.isEmpty)

        let storageOnly = try SessionCommands.execute("""
            TBOXCOX C1;
              LAMBDA 0;
              STORE C2.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(storageOnly.issue)
        XCTAssertTrue(storageOnly.reports.isEmpty)
        XCTAssertEqual(storageOnly.worksheet.columns.last?.sampleNumbers, [2, 5, 4, 12].map(log))

        let overwrite = try SessionCommands.execute("""
            TBOXCOX C1;
              LAMBDA 0;
              TMETHOD;
              STORE C1.
            """, workbook: workbook, sheetID: sheet.id)
        XCTAssertNil(overwrite.issue)
        let replaced = SigmaProject(workbook: overwrite.workbook, runs: overwrite.reports)
        XCTAssertTrue(replaced.isOutdated(try XCTUnwrap(overwrite.reports.first)))
    }
}
