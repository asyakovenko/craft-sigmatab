import Foundation
import XCTest
@testable import SigmaCore

final class VariableAcceptanceSamplingTests: XCTestCase {
    func testPublishedPlansAndStorage() throws {
        let sheet = Worksheet(id: 1, name: "Планы", rowCount: 0, columns: [])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let result = try SessionCommands.execute("""
            VASAMPLING;
              CREATE;
              LSPEC 0.09;
              SIGMA 0.025;
              LOTSIZE 2500;
              AQL 100;
              RQL 300;
              PPM;
              SSIZE C1;
              SANUMBER C2;
              SPACCEPT C3;
              SATI C4.
            VASAMPLING;
              CREATE;
              LSPEC .395;
              USPEC .415;
              LOTSIZE 3600;
              AQL 100;
              RQL 600;
              PPM;
              GAREGION;
              SSIZE C5;
              SANUMBER C6.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(result.issue)
        let columns = result.worksheet.columns
        guard columns.count == 6 else { return XCTFail("Expected six output columns") }
        XCTAssertEqual(columns[0].sampleNumbers, [104])
        XCTAssertEqual(try XCTUnwrap(columns[1].sampleNumbers.first ?? nil), 3.557503095496762, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(columns[2].sampleNumbers.first ?? nil), 0.9502332935160827, accuracy: 1e-8)
        XCTAssertEqual(try XCTUnwrap(columns[3].sampleNumbers.last ?? nil), 2261.3515517004694, accuracy: 1e-4)
        XCTAssertEqual(columns[4].sampleNumbers, [259])
        XCTAssertEqual(try XCTUnwrap(columns[5].sampleNumbers.first ?? nil), 3.4491447510542783, accuracy: 1e-8)
        let camera = try XCTUnwrap(result.reports.last?.variableAcceptanceSampling?.evaluations.first)
        XCTAssertEqual(try XCTUnwrap(camera.points[0].accepting), 0.9511248331390809, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(camera.points[1].accepting), 0.10289908854690091, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(camera.maximumDeviation), 0.0027594655, accuracy: 1e-9)
        XCTAssertEqual(camera.region.count, 103)
        let project = SigmaProject(workbook: result.workbook, runs: result.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testPublishedObservationDecision() throws {
        guard let samples = ProcessInfo.processInfo.environment["MINITAB_VARIABLE_ACCEPTANCE_SAMPLES"] else {
            throw XCTSkip("Set MINITAB_VARIABLE_ACCEPTANCE_SAMPLES to the official Minitab sample folder.")
        }
        let input = URL(fileURLWithPath: samples).appendingPathComponent("CameraLensThickness.MWX")
        let book = try WorkbookReading.read(input)
        let sheet = try XCTUnwrap(book.sheets.first)
        let outcome = try SessionCommands.execute("""
            ARDECISION C1;
              LSPEC .395;
              USPEC .415;
              CDISTANCE 3.44914.
            """, workbook: book, sheetID: sheet.id)
        XCTAssertNil(outcome.issue)
        let report = try XCTUnwrap(outcome.reports.first?.acceptanceDecision)
        XCTAssertFalse(report.accepted)
        XCTAssertEqual(report.plan.sampleSize, 259)
        XCTAssertEqual(report.mean, 0.403108, accuracy: 5e-7)
        XCTAssertEqual(report.deviation, 0.0469204, accuracy: 5e-8)
        XCTAssertEqual(try XCTUnwrap(report.lowerZ), 0.172803, accuracy: 5e-7)
        XCTAssertEqual(try XCTUnwrap(report.upperZ), 0.253452, accuracy: 5e-7)
        XCTAssertEqual(try XCTUnwrap(report.maximumDeviation), 0.0027594687456, accuracy: 1e-12)
        XCTAssertEqual(outcome.workbook, book)
    }

    func testPublishedComparisonBroadcastAndWallis() throws {
        var options = VariableAcceptanceSampling.Options()
        options.specifications = .init(lower: 0.09, sigma: 0.025)
        options.unit = .ppm
        options.aql = 100
        options.rql = 300
        options.lotSize = 2500
        let result = try VariableAcceptanceSampling.run(.compare(sampleSizes: [50, 75, 100, 104],
                                                                 criticalDistances: [3.5575]), options: options)
        XCTAssertEqual(result.evaluations.map(\.plan.sampleSize), [50, 75, 100, 104])
        XCTAssertEqual(result.evaluations.map { ($0.consumerRisk ?? 0) * 1000 }.map { Int($0.rounded()) },
                       [187, 138, 104, 100])
        XCTAssertEqual(try XCTUnwrap(result.evaluations.first?.maximumOutgoingQuality?.outgoingQuality),
                       96.8, accuracy: 0.05)

        options.specifications = .init(lower: 0.395, upper: 0.415, wallis: true)
        options.rql = 600
        options.acceptanceRegion = true
        let wallis = try VariableAcceptanceSampling.run(.compare(sampleSizes: [259], criticalDistances: [3.44914]), options: options)
        XCTAssertEqual(try XCTUnwrap(wallis.evaluations.first?.maximumDeviation), 0.0027532722532993, accuracy: 1e-12)
        XCTAssertEqual(wallis.evaluations.first?.region.count, 101)

        options.specifications = .init(lower: 0, upper: 2, sigma: 1)
        options.aql = 100
        options.rql = 200
        XCTAssertThrowsError(try VariableAcceptanceSampling.run(.create, options: options))
        XCTAssertThrowsError(try VariableAcceptanceSampling.run(.compare(sampleSizes: [259], criticalDistances: [3.44914]),
                                                                 options: options, cancellation: { throw CancellationError() }))
    }

    func testKnownSigmaDecisionAndInvalidOptions() throws {
        let column = Column(id: "C1", name: "Толщина", kind: .numeric,
                            values: [.number(4.05), .missing, .number(4.1), .number(3.95)])
        let sheet = Worksheet(id: 1, name: "Измерения", rowCount: 4, columns: [column])
        let book = Workbook(name: sheet.name, sheets: [sheet])
        let valid = try SessionCommands.execute("""
            ARDECISION C1;
              USPEC 4.4;
              SIGMA .1;
              CDISTANCE 3.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(valid.issue)
        XCTAssertEqual(valid.reports.first?.acceptanceDecision?.accepted, true)
        let invalid = try SessionCommands.execute("""
            ARDECISION C1;
              LSPEC 5;
              USPEC 4;
              CDISTANCE 3.
            """, workbook: book, sheetID: 1)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }
}
