import Foundation
import XCTest
@testable import SigmaCore

final class IntervalReliabilityTests: XCTestCase {
    func testPublishedMufflerDistributionID() throws {
        let folder = ProcessInfo.processInfo.environment["MINITAB_INTERVAL_RELIABILITY_SAMPLES"]
            ?? NSHomeDirectory() + "/Documents/REA/Minitab-22/20261125-analysis-components/arbitrary-censored-distribution-id"
        let url = URL(fileURLWithPath: folder).appendingPathComponent("MufflerReliability.MWX")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Provide MufflerReliability.MWX.") }
        let book = try WorkbookReading.read(url)
        let sheet = try XCTUnwrap(book.sheets.first)
        let outcome = try SessionCommands.execute("""
            IDIDENTIFICATION C1 C4 C2 C5;
              FREQUENCY C3 C6;
              WEIBULL;
              LNORMAL;
              LLOGISTIC;
              EXPONENTIAL;
              PTILES 1 10 50.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        XCTAssertEqual(outcome.reports.count, 1)
        let result = try XCTUnwrap(outcome.reports.first?.reliabilityDistributionID)
        XCTAssertEqual(outcome.reports.first?.title, IntervalReliability.title)
        XCTAssertEqual(result.samples.map(\.failures), [966, 839])
        XCTAssertEqual(result.samples.map(\.censored), [83, 210])
        XCTAssertEqual(result.samples.map { $0.intervalCounts?.left }, [1, 0])
        XCTAssertEqual(result.samples.map(\.missing), [0, 2])
        let new = result.samples[1]
        for (i, reference) in [37_265.1, 43_817.7, 41_843.3, 941.789].enumerated() {
            let fit = new.candidates[i]
            XCTAssertNil(fit.issue)
            XCTAssertEqual(try XCTUnwrap(fit.percentiles.first.flatMap { $0 }?.value), reference, accuracy: 0.1)
        }
        for (i, reference) in [7.278, 7.322, 7.277, 8.305].enumerated() {
            XCTAssertEqual(try XCTUnwrap(new.candidates[i].statistic), reference, accuracy: 0.001)
        }
        let firstPercentile = try XCTUnwrap(new.candidates[0].percentiles[0])
        XCTAssertEqual(try XCTUnwrap(firstPercentile.standardError), 938.485, accuracy: 0.04)
        XCTAssertEqual(try XCTUnwrap(firstPercentile.lower), 35_470.3, accuracy: 0.2)
        XCTAssertEqual(new.points.map(\.time), [30_000, 40_000, 50_000, 60_000, 70_000, 80_000, 90_000])
        XCTAssertEqual(new.points[2].probability, 48.0 / 1049, accuracy: 1e-12)
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testTurnbullSupportsOverlappingEndpointsAndExactFailures() throws {
        let rows = [
            IntervalReliability.Observation(lower: 0, upper: 2, frequency: 2),
            IntervalReliability.Observation(lower: 1, upper: 3, frequency: 2),
            IntervalReliability.Observation(lower: 2, upper: 4, frequency: 2),
            IntervalReliability.Observation(lower: 5, upper: 5, frequency: 2),
            IntervalReliability.Observation(lower: 5, upper: .infinity, frequency: 2),
        ]
        let masses = try IntervalReliability.turnbull(rows, cancellation: {})
        XCTAssertEqual(masses.map(\.lower), [1, 2, 5, 5])
        XCTAssertEqual(masses.map(\.upper), [2, 3, 5, .infinity])
        XCTAssertEqual(masses.map(\.probability), [0.3, 0.3, 0.2, 0.2])
    }

    func testBothWarrantyLayoutsAndSessionStorage() throws {
        func make(_ id: Int, _ values: [Double?]) -> Column {
            Column(id: "C\(id)", name: "C\(id)", kind: .numeric, values: values.map { $0.map(Cell.number) ?? .missing })
        }
        let byColumn = [
            make(1, [10_000, 15_000, 23_000, 32_000]), make(2, [50, nil, nil, nil]),
            make(3, [60, 78, nil, nil]), make(4, [100, 130, 275, nil]), make(5, [300, 200, 600, 400]),
        ]
        let byRow = [
            make(1, [10_000, 50, 60, 100, 300]), make(2, [15_000, 78, 130, 200, nil]),
            make(3, [23_000, 275, 600, nil, nil]), make(4, [32_000, 400, nil, nil, nil]),
        ]
        let first = try IntervalReliability.warranty(byColumn, shipmentsInFirstRow: false)
        let second = try IntervalReliability.warranty(byRow, shipmentsInFirstRow: true)
        XCTAssertEqual(first.lower.sampleNumbers, [0, 1, 2, 3, 1, 2, 3, 4])
        XCTAssertEqual(first.upper.sampleNumbers, [1, 2, 3, 4, nil, nil, nil, nil])
        XCTAssertEqual(first.frequency?.sampleNumbers, [803, 790, 300, 300, 31_600, 22_125, 14_592, 9490])
        XCTAssertEqual(first.frequency, second.frequency)
        let sheet = Worksheet(id: 1, name: "Возвраты", rowCount: 4, columns: byColumn)
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let outcome = try SessionCommands.execute("""
            IDIDENTIFICATION C1-C5;
              WDATA;
              STWDATA;
              WEIBULL.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let saved = try XCTUnwrap(outcome.workbook.sheets.first)
        XCTAssertEqual(saved.columns.count, 8)
        XCTAssertEqual(saved.columns.last?.sampleNumbers, first.frequency?.sampleNumbers)
        XCTAssertEqual(outcome.reports.first?.reliabilityDistributionID?.samples.first?.intervalCounts?.interval, 2193)
        XCTAssertEqual(outcome.reports.first?.inputs, byColumn.map(\.name))
        let rows = Worksheet(id: 1, name: "Возвраты", rowCount: 5, columns: byRow)
        let converted = try SessionCommands.execute("""
            TWARRANTY C1-C4;
              SHPROW;
              STWDATA C6-C8.
            """, workbook: Workbook(name: rows.name, sheets: [rows]), sheetID: rows.id)
        XCTAssertNil(converted.issue)
        XCTAssertTrue(converted.reports.isEmpty)
        let frequencies = try XCTUnwrap(converted.workbook.sheets[0].columns.first { $0.id == "C8" })
        XCTAssertEqual(frequencies.sampleNumbers, first.frequency?.sampleNumbers)
        let invalid = try SessionCommands.execute("""
            IDIDENTIFICATION C1-C5;
              STWDATA.
            """, workbook: book, sheetID: sheet.id)
        let malformed = try SessionCommands.execute("""
            TWARRANTY C1-C5;
              STWDATA C6 C7.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertTrue(malformed.issue?.contains("STWDATA") == true)
        XCTAssertEqual(malformed.workbook, book)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }
}
