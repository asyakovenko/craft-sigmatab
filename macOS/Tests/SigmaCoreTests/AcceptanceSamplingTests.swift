import XCTest
@testable import SigmaCore

final class AcceptanceSamplingTests: XCTestCase {
    private var book: Workbook {
        Workbook(name: "Партия", sheets: [Worksheet(id: 1, name: "Планы", rowCount: 0, columns: [])])
    }

    func testPublishedPlansAndStoredResults() throws {
        let outcome = try SessionCommands.execute("""
            AASA 1;
              CREATE;
              AQL 1.5;
              RQL 10;
              PERCENT;
              LOTSIZE 5000;
              GOC;
              GAOQ;
              GATI;
              ONEGRAPH;
              SSIZE C1;
              SANUMBER C2;
              SDEFECTIVES C3;
              SPACCEPT C4;
              SPREJECT C5;
              SAOQ C6;
              SATI C7.
            AASA 1;
              COMPARE;
              SIZE 52 25;
              ANUMBER 2 1;
              PERCENT;
              AQL 1.5;
              RQL 10;
              LOTSIZE 5000;
              SAOQ C8.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(outcome.issue)
        let sizes = outcome.worksheet.columns.map(\.sampleNumbers)
        guard sizes.count == 8 else { return XCTFail("Expected eight result columns") }
        XCTAssertEqual(sizes[0], [52])
        XCTAssertEqual(sizes[1], [2])
        XCTAssertEqual(sizes[2], [1.5, 10])
        XCTAssertEqual(try XCTUnwrap(sizes[3][0]), 0.9567002835709886, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(sizes[4][1]), 0.9033667148627478, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(sizes[5][0]), 1.4201259009327756, accuracy: 1e-11)
        XCTAssertEqual(try XCTUnwrap(sizes[6][1]), 4521.858505140875, accuracy: 1e-8)
        XCTAssertEqual(sizes[7].count, 4)
        XCTAssertEqual(try XCTUnwrap(sizes[7][3]), 2.6984987692905986, accuracy: 1e-10)
        XCTAssertEqual(outcome.reports.count, 2)
        let created = try XCTUnwrap(outcome.reports.first?.acceptanceSampling)
        XCTAssertTrue(created.options.oneGraph)
        XCTAssertEqual(created.options.curves, [.oc, .aoq, .ati])
        let peak = try XCTUnwrap(created.evaluations.first?.maximumOutgoingQuality)
        XCTAssertEqual(try XCTUnwrap(peak.outgoingQuality), 2.60302037402, accuracy: 1e-9)
        XCTAssertEqual(peak.quality, 4.29970039608645, accuracy: 2e-6)
        let project = SigmaProject(workbook: outcome.workbook, runs: outcome.reports)
        XCTAssertEqual(try SigmaProject.decode(project.encode()), project)
    }

    func testPoissonFiniteLotAndAlternatives() throws {
        let outcome = try SessionCommands.execute("""
            AASA 2;
              CREATE;
              PROPORTION;
              AQL .01;
              RQL .06;
              SSIZE C1;
              SANUMBER C2.
            AASA 1;
              CREATE;
              PROPORTION;
              AQL .016;
              RQL .10;
              HYPERGEOMETRIC;
              LOTSIZE 500;
              SSIZE C3;
              SANUMBER C4.
            AASA 1;
              CREATE;
              PROPORTION;
              AQL .015;
              RQL .10;
              UBALPHA .06;
              UBBETA .12;
              SSIZE C5;
              SANUMBER C6.
            """, workbook: book, sheetID: 1)
        XCTAssertNil(outcome.issue)
        let sizes = outcome.worksheet.columns.map(\.sampleNumbers)
        guard sizes.count == 6 else { return XCTFail("Expected six result columns") }
        XCTAssertEqual(Array(sizes.prefix(4)), [[112], [3], [50], [2]])
        XCTAssertEqual(sizes[4], [50, 51, 52])
        XCTAssertEqual(sizes[5], [2, 2, 2])
    }

    func testInterpolationAndBroadcastWithoutCriteria() throws {
        var options = AcceptanceSampling.Options()
        options.model = .hypergeometric
        options.unit = .ppm
        options.lotSize = 500
        options.additionalLevels = [15_000]
        let result = try AcceptanceSampling.run(.compare(sampleSizes: [52], acceptanceNumbers: [2, 3]), options: options)
        XCTAssertEqual(result.evaluations.map(\.plan.acceptanceNumber), [2, 3])
        let point = try XCTUnwrap(result.evaluations.first?.points.first)
        XCTAssertEqual(point.quality, 15_000)
        XCTAssertEqual(point.accepting, 0.9658253270086916, accuracy: 1e-12)
        XCTAssertThrowsError(try AcceptanceSampling.run(.compare(sampleSizes: [501], acceptanceNumbers: [2]), options: options))
        XCTAssertThrowsError(try AcceptanceSampling.run(.compare(sampleSizes: [52], acceptanceNumbers: [2]),
                                                        options: options, cancellation: { throw CancellationError() }))
    }

    func testInvalidStorageLeavesWorksheetUnchanged() throws {
        let invalid = try SessionCommands.execute("""
            AASA 1;
              COMPARE;
              SIZE 52;
              ANUMBER 2 3;
              SSIZE C1;
              SANUMBER C1.
            """, workbook: book, sheetID: 1)
        XCTAssertNotNil(invalid.issue)
        XCTAssertEqual(invalid.workbook, book)
    }
}
